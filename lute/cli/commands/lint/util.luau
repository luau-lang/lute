const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const utils = require("@std/syntax/utils")

-- Peel parentheses and type assertions so a rule matches the expression inside them.
const function unwrap(expr: syntax.CstExpr): syntax.CstExpr
	while expr.tag == "group" or expr.tag == "cast" do
		if expr.tag == "group" then
			expr = expr.expression
		else
			expr = expr.operand
		end
	end
	return expr
end

-- Every `location`, `argLocation` and `indexLocation` is a span, and spans only say where a node is.
const SPAN_METATABLE = getmetatable(syntax.span.create({ beginLine = 1, beginColumn = 1, endLine = 1, endColumn = 1 }))

type Tree = { [unknown]: unknown }

-- A token comparison stops at its text, so comments in its trivia are skipped unless asked for.
const function sameComments(left: { syntax.Trivia }, right: { syntax.Trivia }): boolean
	local rightIndex = 1
	for _, triv in left do
		if triv.tag == "whitespace" then
			continue
		end
		while right[rightIndex] and right[rightIndex].tag == "whitespace" do
			rightIndex += 1
		end
		const other = right[rightIndex]
		if other == nil or other.tag ~= triv.tag or other.text ~= triv.text then
			return false
		end
		rightIndex += 1
	end
	while right[rightIndex] and right[rightIndex].tag == "whitespace" do
		rightIndex += 1
	end
	return right[rightIndex] == nil
end

const function sameSyntax(left: unknown, right: unknown, commentsCount: boolean): boolean
	if left == right then
		return true
	end
	if typeof(left) ~= "table" or typeof(right) ~= "table" then
		return false
	end

	const leftTree = left :: Tree
	const rightTree = right :: Tree
	if leftTree.kind == "token" and rightTree.kind == "token" then
		if leftTree.text ~= rightTree.text then
			return false
		end
		if not commentsCount then
			return true
		end
		const leftToken = left :: syntax.CstToken
		const rightToken = right :: syntax.CstToken
		return sameComments(leftToken.leadingTrivia, rightToken.leadingTrivia)
			and sameComments(leftToken.trailingTrivia, rightToken.trailingTrivia)
	end

	-- `pairs`, because a punctuated list would otherwise iterate only its nodes and skip its separators.
	for key, value in pairs(leftTree) do
		if getmetatable(value :: any) ~= SPAN_METATABLE and not sameSyntax(value, rightTree[key], commentsCount) then
			return false
		end
	end
	for key, value in pairs(rightTree) do
		if getmetatable(value :: any) ~= SPAN_METATABLE and leftTree[key] == nil then
			return false
		end
	end
	return true
end

const function containsSyntax(nodes: { read syntax.CstNode }, node: syntax.CstNode, commentsCount: boolean?): boolean
	const countComments = if commentsCount then commentsCount else false
	for _, other in nodes do
		if sameSyntax(other, node, countComments) then
			return true
		end
	end
	return false
end

-- A call can return something different each time it runs.
const function containsCall(expr: syntax.CstExpr): boolean
	return #query.findAllFromRoot(expr, utils.isExprCall).nodes > 0
end

const function containsComment(trivia: { syntax.Trivia }): boolean
	for _, triv in trivia do
		if triv.tag ~= "whitespace" then
			return true
		end
	end
	return false
end

const function isBlockEmpty(
	body: syntax.CstStatBlock,
	commentsCount: boolean,
	leadingTrivia: { syntax.Trivia },
	trailingTrivia: { syntax.Trivia }
): boolean
	-- If the block has statements, it's not empty
	if #body.statements > 0 then
		return false
	end

	-- If comments_count is false, we consider blocks with only comments as empty
	if not commentsCount then
		return true
	end

	-- if comments_count is true, the block is not empty when it contains comments.
	if containsComment(leadingTrivia) or containsComment(trailingTrivia) then
		return false
	end

	return true
end

return table.freeze({
	containsCall = containsCall,
	containsComment = containsComment,
	containsSyntax = containsSyntax,
	isBlockEmpty = isBlockEmpty,
	unwrap = unwrap,
})

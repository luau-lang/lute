const syntax = require("@std/syntax")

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

-- Fields that only say where a node is.
const POSITION_FIELDS: { [string]: true } = {
	location = true,
	argLocation = true,
	indexLocation = true,
}

type Tree = { [unknown]: unknown }

const function sameSyntax(left: unknown, right: unknown): boolean
	if left == right then
		return true
	end
	if typeof(left) ~= "table" or typeof(right) ~= "table" then
		return false
	end

	const leftTree = left :: Tree
	const rightTree = right :: Tree
	if leftTree.kind == "token" and rightTree.kind == "token" then
		return leftTree.text == rightTree.text
	end

	-- `pairs`, because a punctuated list would otherwise iterate only its nodes and skip its separators.
	for key, value in pairs(leftTree) do
		if not POSITION_FIELDS[key :: string] and not sameSyntax(value, rightTree[key]) then
			return false
		end
	end
	for key in pairs(rightTree) do
		if not POSITION_FIELDS[key :: string] and leftTree[key] == nil then
			return false
		end
	end
	return true
end

const function containsSyntax<T>(nodes: { T }, node: unknown): boolean
	for _, other in nodes do
		if sameSyntax(other, node) then
			return true
		end
	end
	return false
end

const function spanFrom(first: syntax.Span, last: syntax.Span): syntax.Span
	return syntax.span.create({
		beginLine = first.beginLine,
		beginColumn = first.beginColumn,
		endLine = last.endLine,
		endColumn = last.endColumn,
	})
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
	containsComment = containsComment,
	containsSyntax = containsSyntax,
	isBlockEmpty = isBlockEmpty,
	spanFrom = spanFrom,
	unwrap = unwrap,
})

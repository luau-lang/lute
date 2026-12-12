const printer = require("@std/syntax/printer")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const tableext = require("@std/tableext")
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

-- Checks whether `nodes` contains a node equivalent to `node`. Whitespace never counts, and comments count only when `commentsCount` is set.
const function containsSyntax(nodes: { read syntax.CstNode }, node: syntax.CstNode, commentsCount: boolean?): boolean
	const options = { ignoreWhitespace = true, ignoreComments = not commentsCount }
	const printed = printer.printNode(node, nil, options)
	return tableext.any(nodes, function(other)
		return printer.printNode(other, nil, options) == printed
	end)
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

-- Checks for a comment between the first and last tokens of `nodes`. A fix that replaces their span would delete it.
const function containsCommentWithin(nodes: { syntax.CstNode }): boolean
	const tokens: { syntax.CstToken } = {}
	for _, node in nodes do
		for _, token in
			query.findAllFromRoot(node, function(n: syntax.CstNode): syntax.CstToken?
				return if n.kind == "token" then n else nil
			end).nodes
		do
			table.insert(tokens, token)
		end
	end
	table.sort(tokens, function(a: syntax.CstToken, b: syntax.CstToken): boolean
		return a.location.beginLine < b.location.beginLine
			or (a.location.beginLine == b.location.beginLine and a.location.beginColumn < b.location.beginColumn)
	end)
	for i, token in tokens do
		if
			(i > 1 and containsComment(token.leadingTrivia)) or (i < #tokens and containsComment(token.trailingTrivia))
		then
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
	containsCommentWithin = containsCommentWithin,
	containsSyntax = containsSyntax,
	isBlockEmpty = isBlockEmpty,
	unwrap = unwrap,
})

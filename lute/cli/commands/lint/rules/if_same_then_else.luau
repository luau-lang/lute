const lintTypes = require("@lint")
const path = require("@std/path")
const printer = require("@std/syntax/printer")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const tableext = require("@std/tableext")
const utils = require("@std/syntax/utils")

const name = "if_same_then_else"
const message =
	"This branch has the same body as an earlier branch of the same `if`. Combine the conditions or change one of the bodies."
const target = "https://lute.luau.org/cli/lint/if_same_then_else.html"

-- Like `util.containsSyntax`. A rule that is off by default is turned on by copying its file into a project, so it can't
-- require `../util`.
const function containsSyntax(nodes: { read syntax.CstNode }, node: syntax.CstNode, commentsCount: boolean?): boolean
	const options = { ignoreWhitespace = true, ignoreComments = not commentsCount }
	const printed = printer.printNode(node, nil, options)
	return tableext.any(nodes, function(other)
		return printer.printNode(other, nil, options) == printed
	end)
end

-- `if local` can give different semantics to identical bodies, and `empty_if_block` already covers an empty one.
const function addComparable(blocks: { syntax.CstStatBlock }, block: syntax.CstStatBlock, binding: syntax.CstLocal?)
	if binding == nil and #block.statements > 0 then
		table.insert(blocks, block)
	end
end

const function comparableBlocks(ifStat: syntax.CstStatIf): { syntax.CstStatBlock }
	const blocks: { syntax.CstStatBlock } = {}

	addComparable(blocks, ifStat.thenBlock, ifStat.conditionLocal)
	for _, elseIfStat in ifStat.elseifs do
		addComparable(blocks, elseIfStat.thenBlock, elseIfStat.conditionLocal)
	end
	if ifStat.elseBlock then
		addComparable(blocks, ifStat.elseBlock, nil)
	end

	return blocks
end

-- A block's own location is the gap from after `then` to the next keyword, so it would underline whitespace.
const function statementsSpan(block: syntax.CstStatBlock): syntax.Span
	const first = block.statements[1].location
	const last = block.statements[#block.statements].location
	return syntax.span.create({
		beginLine = first.beginLine,
		beginColumn = first.beginColumn,
		endLine = last.endLine,
		endColumn = last.endColumn,
	})
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const commentsCount = if context.options and context.options.comments_count
		then context.options.comments_count :: boolean
		else false

	const violations: { lintTypes.LintViolation } = {}

	query.findAllFromRoot(cst, utils.isStatIf):forEach(function(ifStat)
		const earlier: { syntax.CstStatBlock } = {}

		for _, block in comparableBlocks(ifStat) do
			if containsSyntax(earlier, block, commentsCount) then
				const violation: lintTypes.LintViolation = {
					lintname = name,
					location = statementsSpan(block),
					message = message,
					severity = "warning",
					sourcepath = sourcepath,
					target = target,
				}
				table.insert(violations, violation)
			else
				table.insert(earlier, block)
			end
		end
	end)

	return violations
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

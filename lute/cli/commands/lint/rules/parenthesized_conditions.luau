local lintTypes = require("@lint")
local path = require("@std/path")
local query = require("@std/syntax/query")
local syntax = require("@std/syntax")
local syntaxPrinter = require("@std/syntax/printer")
local util = require("../util")

local name = "parenthesized_conditions"
local message = "Luau doesn't require parentheses around conditions. You can remove them for readability."
local target = "https://lute.luau.org/cli/lint/parenthesized_conditions.html"

-- Replacing the group with the expression inside it drops the trivia of its parentheses, so a group holding a comment
-- is reported without a fix.
local function fixFor(group: syntax.CstExprGroup): index<lintTypes.LintViolation, "suggestedfix">
	if util.containsCommentWithin({ group }) then
		return nil
	end
	return { fix = syntaxPrinter.printNode(group.expression) }
end

local function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	local violations: { lintTypes.LintViolation } = {}

	query
		.findAllFromRoot(cst, function(node: syntax.CstNode): (syntax.CstExprIfElse | syntax.CstStatIf)?
			if (node.kind == "expr" or node.kind == "stat") and node.tag == "conditional" then
				return node
			end
			return nil
		end)
		:forEach(function(ifStat)
			if ifStat.condition.tag == "group" then
				table.insert(violations, {
					lintname = name,
					location = ifStat.condition.location,
					message = message,
					severity = "info" :: "info", -- LUAUFIX cast needed because severity isn't inferred as a singleton
					sourcepath = sourcepath,
					suggestedfix = fixFor(ifStat.condition),
					target = target,
				})
			end

			for _, elseIfStat in ifStat.elseifs do
				if elseIfStat.condition.tag == "group" then
					table.insert(violations, {
						lintname = name,
						location = elseIfStat.condition.location,
						message = message,
						severity = "info" :: "info", -- LUAUFIX cast needed because severity isn't inferred as a singleton
						sourcepath = sourcepath,
						suggestedfix = fixFor(elseIfStat.condition),
						target = target,
					})
				end
			end
		end)

	query
		.findAllFromRoot(cst, function(node: syntax.CstNode): (syntax.CstStatWhile | syntax.CstStatRepeat)?
			if node.kind == "stat" and (node.tag == "while" or node.tag == "repeat") then
				return node
			end
			return nil
		end)
		:filter(function(n)
			return n.condition.tag == "group"
		end)
		:forEach(function(n)
			table.insert(violations, {
				lintname = name,
				location = n.condition.location,
				message = message,
				severity = "info" :: "info", -- LUAUFIX cast needed because severity isn't inferred as a singleton
				sourcepath = sourcepath,
				suggestedfix = fixFor(n.condition :: syntax.CstExprGroup),
				target = target,
			})
		end)

	return violations
end

local rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

local lintTypes = require("@lint")
local path = require("@std/path")
local query = require("@std/syntax/query")
local stringext = require("@std/stringext")
local syntax = require("@std/syntax")
local syntaxPrinter = require("@std/syntax/printer")
local util = require("../util")
local utils = require("@std/syntax/utils")

local name = "constant_table_comparison"
local message = "Comparing a table reference to a table literal will always evaluate to `false`."
local target = "https://lute.luau.org/cli/lint/constant_table_comparison.html"

local function isTableLiteral(expr: syntax.CstExpr): boolean
	return util.unwrap(expr).tag == "table"
end

local function isEmptyTableLiteral(expr: syntax.CstExpr): boolean
	local inner = util.unwrap(expr)
	return inner.tag == "table" and #inner.entries == 0
end

local function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	return query
		.findAllFromRoot(cst, utils.isExprBinary)
		:filter(function(bin)
			return bin.operator.text == "==" or bin.operator.text == "~="
		end)
		:filter(function(bin)
			return isTableLiteral(bin.rhsOperand) or isTableLiteral(bin.lhsOperand)
		end)
		:mapToArray(
			function(
				bin: syntax.CstExprBinary
			): lintTypes.LintViolation -- LUAUFIX: Bidirectional inference of generics should let us not need this annotation
				local suggestedFix: string? = nil
				local operand = if isEmptyTableLiteral(bin.lhsOperand)
					then bin.rhsOperand
					elseif isEmptyTableLiteral(bin.rhsOperand) then bin.lhsOperand
					else nil
				-- The fix replaces the whole comparison, so a comment inside it would be lost. A comment before it stays
				-- where it is, so it isn't printed into the fix.
				if operand and not util.containsCommentWithin({ bin }) then
					local printed = stringext.trim(syntaxPrinter.printNode(operand, nil, { ignoreComments = true }))
					suggestedFix = `next({printed}) {bin.operator.text} nil`
				end

				return {
					lintname = name,
					location = bin.location,
					message = message,
					severity = "warning",
					sourcepath = sourcepath,
					suggestedfix = if suggestedFix ~= nil
						then {
							fix = suggestedFix,
						}
						else nil,
					target = target,
				}
			end
		)
end

local rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const util = require("@std/commands/lint/util")
const utils = require("@std/syntax/utils")

const name = "ifs_same_cond"
const message =
	"This `elseif` has the same condition as an earlier branch, so it never runs. Remove it or change the condition."
const target = "https://lute.luau.org/cli/lint/ifs_same_cond.html"

const function repeatedConditions(conditions: { syntax.CstExpr }): { syntax.CstExpr }
	const repeated: { syntax.CstExpr } = {}
	const earlier: { syntax.CstExpr } = {}

	for _, condition in conditions do
		if util.containsCall(condition) then
			continue
		end

		if util.containsSyntax(earlier, condition) then
			table.insert(repeated, condition)
		else
			table.insert(earlier, condition)
		end
	end

	return repeated
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const violations: { lintTypes.LintViolation } = {}

	const function report(conditions: { syntax.CstExpr })
		for _, condition in repeatedConditions(conditions) do
			const violation: lintTypes.LintViolation = {
				lintname = name,
				location = condition.location,
				message = message,
				severity = "warning",
				sourcepath = sourcepath,
				target = target,
			}
			table.insert(violations, violation)
		end
	end

	query.findAllFromRoot(cst, utils.isStatIf):forEach(function(ifStat)
		const conditions = { ifStat.condition }
		for _, elseIfStat in ifStat.elseifs do
			table.insert(conditions, elseIfStat.condition)
		end
		report(conditions)
	end)

	query.findAllFromRoot(cst, utils.isExprIfElse):forEach(function(ifExpr)
		const conditions = { ifExpr.condition }
		for _, elseIfExpr in ifExpr.elseifs do
			table.insert(conditions, elseIfExpr.condition)
		end
		report(conditions)
	end)

	return violations
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

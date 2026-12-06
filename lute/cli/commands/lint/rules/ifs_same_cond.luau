const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const util = require("../util")
const utils = require("@std/syntax/utils")

const name = "ifs_same_cond"
const message =
	"This `elseif` has the same condition as an earlier branch, so it never runs. Remove it or change the condition."
const target = "https://lute.luau.org/cli/lint/ifs_same_cond.html"

-- A call can return a different value the next time.
const function hasCall(expr: syntax.CstExpr): boolean
	return #query.findAllFromRoot(expr, utils.isExprCall).nodes > 0
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const violations: { lintTypes.LintViolation } = {}

	query.findAllFromRoot(cst, utils.isStatIf):forEach(function(ifStat)
		const earlier: { syntax.CstExpr } = {}
		if not hasCall(ifStat.condition) then
			table.insert(earlier, ifStat.condition)
		end

		for _, elseIfStat in ifStat.elseifs do
			const condition = elseIfStat.condition
			if hasCall(condition) then
				continue
			end

			if util.containsSyntax(earlier, condition) then
				const violation: lintTypes.LintViolation = {
					lintname = name,
					location = condition.location,
					message = message,
					severity = "warning",
					sourcepath = sourcepath,
					target = target,
				}
				table.insert(violations, violation)
			else
				table.insert(earlier, condition)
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

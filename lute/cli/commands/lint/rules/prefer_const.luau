const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const utils = require("@std/syntax/utils")

const name = "prefer_const"
const message = "This binding is never reassigned. Declare it with `const` instead of `local`."
const target = "https://lute.luau.org/cli/lint/prefer_const.html"

const function markWritten(written: { [syntax.CstLocal]: true }, expr: syntax.CstExpr)
	const localExpr = utils.isExprLocal(expr)
	if localExpr then
		written[localExpr["local"]] = true
	end
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const written: { [syntax.CstLocal]: true } = {}

	query.findAllFromRoot(cst, utils.isStatAssign):forEach(function(stat)
		for _, variable in stat.variables do
			markWritten(written, variable)
		end
	end)

	query.findAllFromRoot(cst, utils.isStatCompoundAssign):forEach(function(stat)
		markWritten(written, stat.variable)
	end)

	query.findAllFromRoot(cst, utils.isStatFunction):forEach(function(stat)
		markWritten(written, stat.name)
	end)

	const violations: { lintTypes.LintViolation } = {}

	const function report(location: syntax.Span)
		local suggestedfix = { location = nil :: syntax.Span? }
		suggestedfix.fix = "const"

		const violation: lintTypes.LintViolation = {
			lintname = name,
			location = location,
			message = message,
			severity = "info",
			sourcepath = sourcepath,
			suggestedfix = table.freeze(suggestedfix),
			target = target,
		}
		table.insert(violations, violation)
	end

	query.findAllFromRoot(cst, utils.isStatLocal):forEach(function(stat)
		-- `const` requires an initializer, and it applies to every name in the declaration.
		if stat.equals == nil then
			return
		end
		for _, variable in stat.variables do
			if written[variable] then
				return
			end
		end
		report(stat.localKeyword.location)
	end)

	query.findAllFromRoot(cst, utils.isStatLocalFunction):forEach(function(stat)
		if stat.modifierKeyword.text ~= "local" or written[stat.name] then
			return
		end
		report(stat.modifierKeyword.location)
	end)

	const function reportIfBinding(keyword: syntax.CstToken<"local" | "const">?, binding: syntax.CstLocal?)
		if keyword and keyword.text == "local" and binding and not written[binding] then
			report(keyword.location)
		end
	end

	query.findAllFromRoot(cst, utils.isStatIf):forEach(function(stat)
		reportIfBinding(stat.localKeyword, stat.conditionLocal)
		for _, elseIfStat in stat.elseifs do
			reportIfBinding(elseIfStat.localKeyword, elseIfStat.conditionLocal)
		end
	end)

	query.findAllFromRoot(cst, utils.isExprIfElse):forEach(function(expr)
		reportIfBinding(expr.localKeyword, expr.conditionLocal)
		for _, elseIfExpr in expr.elseifs do
			reportIfBinding(elseIfExpr.localKeyword, elseIfExpr.conditionLocal)
		end
	end)

	return violations
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

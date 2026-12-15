const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const tableext = require("@std/tableext")
const utils = require("@std/syntax/utils")

const name = "prefer_const"
const message = "This binding is never reassigned. Declare it with `const` instead of `local`."
const target = "https://lute.luau.org/cli/lint/prefer_const.html"

type Written = { [syntax.CstLocal]: true }

const function markWritten(written: Written, expr: syntax.CstExpr)
	const localExpr = utils.isExprLocal(expr)
	if localExpr then
		written[localExpr["local"]] = true
	end
end

-- Every local that is the target of `=`, a compound assignment, or `function name()`, at any depth.
const function findWrittenLocals(cst: syntax.CstStatBlock): Written
	const written: Written = {}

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

	return written
end

-- `const` requires an initializer, and it applies to every name in the declaration.
const function localStatementKeywords(cst: syntax.CstStatBlock, written: Written): { syntax.Span }
	const keywords: { syntax.Span } = {}

	query.findAllFromRoot(cst, utils.isStatLocal):forEach(function(stat)
		if stat.equals == nil then
			return
		end
		for _, variable in stat.variables do
			if written[variable] then
				return
			end
		end
		table.insert(keywords, stat.localKeyword.location)
	end)

	return keywords
end

const function localFunctionKeywords(cst: syntax.CstStatBlock, written: Written): { syntax.Span }
	const keywords: { syntax.Span } = {}

	query.findAllFromRoot(cst, utils.isStatLocalFunction):forEach(function(stat)
		if stat.modifierKeyword.text == "local" and not written[stat.name] then
			table.insert(keywords, stat.modifierKeyword.location)
		end
	end)

	return keywords
end

-- `if local x = ...` and `elseif local x = ...`, in statements and in expressions, and `while local x = ...`.
const function conditionBindingKeywords(cst: syntax.CstStatBlock, written: Written): { syntax.Span }
	const keywords: { syntax.Span } = {}

	const function add(keyword: syntax.CstToken<"local" | "const">?, binding: syntax.CstLocal?)
		if keyword and keyword.text == "local" and binding and not written[binding] then
			table.insert(keywords, keyword.location)
		end
	end

	query.findAllFromRoot(cst, utils.isStatIf):forEach(function(stat)
		add(stat.localKeyword, stat.conditionLocal)
		for _, elseIfStat in stat.elseifs do
			add(elseIfStat.localKeyword, elseIfStat.conditionLocal)
		end
	end)

	query.findAllFromRoot(cst, utils.isExprIfElse):forEach(function(expr)
		add(expr.localKeyword, expr.conditionLocal)
		for _, elseIfExpr in expr.elseifs do
			add(elseIfExpr.localKeyword, elseIfExpr.conditionLocal)
		end
	end)

	query.findAllFromRoot(cst, utils.isStatWhile):forEach(function(stat)
		add(stat.localKeyword, stat.conditionLocal)
	end)

	return keywords
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const written = findWrittenLocals(cst)

	const keywords = localStatementKeywords(cst, written)
	tableext.extend(keywords, localFunctionKeywords(cst, written), conditionBindingKeywords(cst, written))

	const violations: { lintTypes.LintViolation } = {}
	for _, keyword in keywords do
		const violation: lintTypes.LintViolation = {
			lintname = name,
			location = keyword,
			message = message,
			severity = "info",
			sourcepath = sourcepath,
			suggestedfix = table.freeze({ fix = "const", location = nil }),
			target = target,
		}
		table.insert(violations, violation)
	end

	return violations
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

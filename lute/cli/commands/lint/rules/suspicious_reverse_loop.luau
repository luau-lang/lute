const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const utils = require("@std/syntax/utils")

const name = "suspicious_reverse_loop"
const message = "This loop runs at most once. Add a step of `-1` to iterate backwards."
const target = "https://lute.luau.org/cli/lint/suspicious_reverse_loop.html"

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

-- `#x - 1` is a subtraction, not a length, so only a length used directly as the start counts.
const function startIsLength(expr: syntax.CstExpr): boolean
	const inner = unwrap(expr)
	return inner.tag == "unary" and inner.operator.text == "#"
end

const function endIsAtMostOne(expr: syntax.CstExpr): boolean
	const inner = unwrap(expr)
	return inner.tag == "number" and inner.value <= 1
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const violations: { lintTypes.LintViolation } = {}

	query.findAllFromRoot(cst, utils.isStatFor):forEach(function(forStat)
		if forStat.step ~= nil or not startIsLength(forStat.from) or not endIsAtMostOne(forStat.to) then
			return
		end

		const violation: lintTypes.LintViolation = {
			lintname = name,
			location = syntax.span.create({
				beginLine = forStat.from.location.beginLine,
				beginColumn = forStat.from.location.beginColumn,
				endLine = forStat.to.location.endLine,
				endColumn = forStat.to.location.endColumn,
			}),
			message = message,
			severity = "warning",
			sourcepath = sourcepath,
			target = target,
		}
		table.insert(violations, violation)
	end)

	return violations
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

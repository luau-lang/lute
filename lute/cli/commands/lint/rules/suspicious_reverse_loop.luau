const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const util = require("../util")
const utils = require("@std/syntax/utils")

const name = "suspicious_reverse_loop"
const message = "This loop runs at most once. Add a step of `-1` to iterate backwards."
const target = "https://lute.luau.org/cli/lint/suspicious_reverse_loop.html"

-- `#x - 1` is a subtraction, not a length, so only a length used directly as the start counts.
const function startIsLength(expr: syntax.CstExpr): boolean
	const inner = util.unwrap(expr)
	return inner.tag == "unary" and inner.operator.text == "#"
end

-- `-1` is a unary minus on the literal `1`, so a negated literal counts as a number too.
const function endIsAtMostOne(expr: syntax.CstExpr): boolean
	const inner = util.unwrap(expr)
	if inner.tag == "unary" and inner.operator.text == "-" then
		const operand = util.unwrap(inner.operand)
		return operand.tag == "number" and -operand.value <= 1
	end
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

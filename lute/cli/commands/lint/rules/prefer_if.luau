const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const util = require("../util")
const utils = require("@std/syntax/utils")

const name = "prefer_if"
const message = "This uses `and` or `or` in place of `if`. Write an `if` expression instead."
const target = "https://lute.luau.org/cli/lint/prefer_if.html"

const function isAndOr(expr: syntax.CstExpr): boolean
	return expr.tag == "binary" and (expr.operator.text == "and" or expr.operator.text == "or")
end

-- `and` / `or` inside a real condition is boolean logic. Mark the condition and the
-- `and` / `or` nodes nested in it, but not arguments of a call inside that condition.
const function markBoolean(seen: { [syntax.CstExpr]: true }, expr: syntax.CstExpr)
	seen[expr] = true
	const inner = util.unwrap(expr)
	seen[inner] = true
	if inner.tag == "binary" then
		markBoolean(seen, inner.lhsOperand)
		markBoolean(seen, inner.rhsOperand)
	elseif inner.tag == "unary" then
		markBoolean(seen, inner.operand)
	end
end

const function conditions(cst: syntax.CstStatBlock): { [syntax.CstExpr]: true }
	const seen: { [syntax.CstExpr]: true } = {}
	query.findAllFromRoot(cst, utils.isStatIf):forEach(function(stat)
		markBoolean(seen, stat.condition)
		for _, clause in stat.elseifs do
			markBoolean(seen, clause.condition)
		end
	end)
	query.findAllFromRoot(cst, utils.isStatWhile):forEach(function(stat)
		markBoolean(seen, stat.condition)
	end)
	query.findAllFromRoot(cst, utils.isStatRepeat):forEach(function(stat)
		markBoolean(seen, stat.condition)
	end)
	query.findAllFromRoot(cst, utils.isExprIfElse):forEach(function(expr)
		markBoolean(seen, expr.condition)
		for _, clause in expr.elseifs do
			markBoolean(seen, clause.condition)
		end
	end)
	return seen
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const inCondition = conditions(cst)
	const chains: { syntax.CstExprBinary } = {}

	query.findAllFromRoot(cst, utils.isExprBinary):forEach(function(expr)
		if isAndOr(expr) and not inCondition[expr] then
			table.insert(chains, expr)
		end
	end)

	-- One warning for `a and b or c`, on the outermost `and` / `or`.
	const inner: { [syntax.CstExprBinary]: true } = {}
	for _, expr in chains do
		const lhs = util.unwrap(expr.lhsOperand)
		const rhs = util.unwrap(expr.rhsOperand)
		if isAndOr(lhs) then
			inner[lhs :: syntax.CstExprBinary] = true
		end
		if isAndOr(rhs) then
			inner[rhs :: syntax.CstExprBinary] = true
		end
	end

	const violations: { lintTypes.LintViolation } = {}
	for _, expr in chains do
		if inner[expr] then
			continue
		end
		const violation: lintTypes.LintViolation = {
			lintname = name,
			location = expr.location,
			message = message,
			severity = "info",
			sourcepath = sourcepath,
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

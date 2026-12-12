local lintTypes = require("@lint")
local path = require("@std/path")
local query = require("@std/syntax/query")
local syntax = require("@std/syntax")
local utils = require("@std/syntax/utils")

local name = "divide_by_zero"
local message = "Dividing by zero gives an infinity or NaN. Write `math.huge`, `-math.huge` or `math.nan` instead."
local target = "https://lute.luau.org/cli/lint/divide_by_zero.html"

local function isZeroLiteral(expr: syntax.CstExpr): boolean
	return expr.kind == "expr" and expr.tag == "number" and expr.value == 0
end

-- Like `util.unwrap`. This rule loads on its own when copied into a rules folder, so it can't require `../util`.
local function unwrap(expr: syntax.CstExpr): syntax.CstExpr
	while expr.tag == "group" or expr.tag == "cast" do
		expr = if expr.tag == "group" then expr.expression else expr.operand
	end
	return expr
end

-- The value of a dividend written as a number, such as `3`, `-3` or `(-3)`. Anything else can be negative, zero,
-- have side effects or have a metamethod, so its result isn't known.
local function literalValue(expr: syntax.CstExpr): number?
	local inner = unwrap(expr)
	if inner.tag == "number" then
		return inner.value
	elseif inner.tag == "unary" and inner.operator.text == "-" then
		local operand = unwrap(inner.operand)
		if operand.tag == "number" then
			return -operand.value
		end
	end
	return nil
end

local function fixFor(operator: string, dividend: number): string
	if operator == "%" or dividend == 0 then
		return "math.nan"
	end
	return if dividend > 0 then "math.huge" else "-math.huge"
end

local function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	return query
		.findAllFromRoot(cst, utils.isExprBinary)
		:filter(function(bin)
			return bin.operator.text == "/" or bin.operator.text == "//" or bin.operator.text == "%"
		end)
		:filter(function(bin)
			return isZeroLiteral(bin.rhsOperand)
		end)
		:mapToArray(
			function(
				n: syntax.CstExprBinary
			): lintTypes.LintViolation? -- LUAUFIX: Bidirectional inference of generics should let us not need this annotation
				local dividend = literalValue(n.lhsOperand)
				return {
					lintname = name,
					location = n.location,
					message = message,
					severity = "warning",
					sourcepath = sourcepath,
					suggestedfix = if dividend then { fix = fixFor(n.operator.text, dividend) } else nil,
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

local divideByZero = require("../../../lute/cli/commands/lint/rules/divide_by_zero")
local suppression = require("../../../lute/cli/commands/lint/suppression")
local syntax = require("@std/syntax")
local test = require("@std/test")

local function reportedLines(source: string, otherRule: string?): ({ number }, { number })
	local parsed = syntax.parse(source)
	local isSuppressed = suppression.checker(parsed.root)
	local violations = divideByZero.lint(parsed.root, nil, { globals = {}, options = {}, eof = parsed.eof })
	local lines, otherLines = {}, {}
	for _, violation in violations do
		if not isSuppressed(violation) then
			table.insert(lines, violation.location.beginLine)
		end
		if otherRule then
			local renamed = table.clone(violation)
			renamed.lintname = otherRule
			if not isSuppressed(renamed) then
				table.insert(otherLines, violation.location.beginLine)
			end
		end
	end
	table.sort(lines)
	table.sort(otherLines)
	return lines, otherLines
end

test.suite("lint suppression", function(suite)
	suite:case("lute-lint-ignore covers the next statement, for the rule it names", function(assert)
		local lines, otherLines = reportedLines(
			[[
local a = 1 / 0
-- lute-lint-ignore(divide_by_zero)
local b = 2 / 0
local c = 3 / 0
]],
			"almost_swapped"
		)

		assert.eq(lines, { 1, 4 })
		assert.eq(otherLines, { 1, 3, 4 })
	end)

	suite:case("lute-lint-ignore on a block's first statement does not cover the rest of the block", function(assert)
		local lines = reportedLines([[
if true then
	-- lute-lint-ignore(divide_by_zero)
	local a = 1 / 0
	local b = 2 / 0
end
]])

		assert.eq(lines, { 4 })
	end)

	suite:case("lute-lint-report overrides an enclosing lute-lint-ignore", function(assert)
		local lines = reportedLines([[
-- lute-lint-ignore(divide_by_zero)
local f = function()
	-- lute-lint-report(divide_by_zero)
	print(1 / 0)
	print(2 / 0)
end

-- lute-lint-ignore(divide_by_zero)
for _ = 1, 2 do
	-- lute-lint-report(divide_by_zero)
	print(3 / 0)
	print(4 / 0)
end

-- lute-lint-ignore(divide_by_zero)
do
	-- lute-lint-report(divide_by_zero)
	print(5 / 0)
	print(6 / 0)
end
]])

		assert.eq(lines, { 4, 11, 18 })
	end)

	suite:case("lute-lint-global-ignore suppresses a rule until a statement opts back in", function(assert)
		local lines, otherLines = reportedLines(
			[[
-- lute-lint-global-ignore(divide_by_zero)
local a = 1 / 0
-- lute-lint-report(divide_by_zero)
local b = 2 / 0
]],
			"almost_swapped"
		)

		assert.eq(lines, { 4 })
		assert.eq(otherLines, { 2, 4 })
	end)

	suite:case("finds the directive on one statement among many", function(assert)
		local statements = {}
		for index = 1, 200 do
			if index == 120 then
				table.insert(statements, "-- lute-lint-ignore(divide_by_zero)")
			end
			table.insert(statements, `print({index} / 0)`)
		end
		local lines = reportedLines(table.concat(statements, "\n"))

		assert.eq(#lines, 199)
		assert.eq(table.find(lines, 121), nil)
		assert.eq(lines[119], 119)
		assert.eq(lines[120], 122)
	end)

	suite:case("a zero-width violation at the end of a statement belongs to that statement", function(assert)
		local parsed = syntax.parse("-- lute-lint-ignore(divide_by_zero)\nlocal a = 1\nlocal b = 2")
		local isSuppressed = suppression.checker(parsed.root)
		local location = syntax.span.create({ beginLine = 2, beginColumn = 12, endLine = 2, endColumn = 12 })

		assert.eq(
			isSuppressed({ lintname = "divide_by_zero", location = location, message = "", severity = "warning" }),
			true
		)
	end)
end)

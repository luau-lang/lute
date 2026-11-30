local spans = require("../../lute/cli/commands/lint/spans")
local syntax = require("@std/syntax")
local test = require("@std/test")

local function span(beginLine: number, beginColumn: number, endLine: number, endColumn: number): syntax.Span
	return { beginLine = beginLine, beginColumn = beginColumn, endLine = endLine, endColumn = endColumn } :: any
end

-- The 1-based positions, within `source`'s top-level statements, of the ones `statementsOverlapping` returns for `s`.
local function overlapping(source: string, s: syntax.Span): { number }
	local block = syntax.parse(source).root
	local positions = {}
	for _, statement in spans.statementsOverlapping(block, s) do
		table.insert(positions, assert(table.find(block.statements, statement)))
	end
	return positions
end

-- Four statements, one per line, each spanning columns 1 to 12 (end exclusive).
local FOUR_LINES = "local a = 1\nlocal b = 2\nlocal c = 3\nlocal d = 4"

test.suite("lint spans.endsBefore", function(suite)
	suite:case("is true when a ends on an earlier line, or earlier on the same line", function(assert)
		assert.eq(spans.endsBefore(span(1, 1, 1, 5), span(2, 1, 2, 5)), true)
		assert.eq(spans.endsBefore(span(1, 1, 1, 5), span(1, 6, 1, 9)), true)
	end)

	suite:case("is false when the spans touch, overlap, or a comes after b", function(assert)
		assert.eq(spans.endsBefore(span(1, 1, 1, 5), span(1, 5, 1, 9)), false)
		assert.eq(spans.endsBefore(span(1, 1, 1, 7), span(1, 5, 1, 9)), false)
		assert.eq(spans.endsBefore(span(2, 1, 2, 5), span(1, 1, 1, 5)), false)
	end)
end)

test.suite("lint spans.statementsOverlapping", function(suite)
	suite:case("returns the one statement a span lies inside", function(assert)
		assert.eq(overlapping(FOUR_LINES, span(2, 7, 2, 8)), { 2 })
	end)

	suite:case("returns every statement a span covers or partly covers, in order", function(assert)
		assert.eq(overlapping(FOUR_LINES, span(2, 1, 3, 12)), { 2, 3 })
		assert.eq(overlapping(FOUR_LINES, span(1, 7, 3, 5)), { 1, 2, 3 })
	end)

	suite:case("includes a statement that ends exactly where the span begins", function(assert)
		assert.eq(overlapping(FOUR_LINES, span(2, 12, 2, 12)), { 2 })
	end)

	suite:case("returns nothing for a span before or after every statement, or an empty block", function(assert)
		assert.eq(overlapping("\n\n" .. FOUR_LINES, span(1, 1, 1, 5)), {})
		assert.eq(overlapping(FOUR_LINES, span(10, 1, 10, 5)), {})
		assert.eq(overlapping("", span(1, 1, 1, 5)), {})
	end)

	suite:case("finds the right statement among many", function(assert)
		local lines = {}
		for index = 1, 100 do
			table.insert(lines, `local v{index} = {index}`)
		end
		local source = table.concat(lines, "\n")

		assert.eq(overlapping(source, span(73, 1, 73, 5)), { 73 })
		assert.eq(overlapping(source, span(1, 1, 1, 5)), { 1 })
		assert.eq(overlapping(source, span(100, 1, 100, 5)), { 100 })
		assert.eq(overlapping(source, span(40, 3, 42, 3)), { 40, 41, 42 })
	end)
end)

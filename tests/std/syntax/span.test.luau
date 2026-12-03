local syntax = require("@std/syntax")
local test = require("@std/test")

local function span(beginLine: number, beginColumn: number, endLine: number, endColumn: number): syntax.Span
	return syntax.span.create({
		beginLine = beginLine,
		beginColumn = beginColumn,
		endLine = endLine,
		endColumn = endColumn,
	})
end

test.suite("syntax.span.endsBefore", function(suite)
	suite:case("is true when a ends on an earlier line, or earlier on the same line", function(assert)
		assert.eq(syntax.span.endsBefore(span(1, 1, 1, 5), span(2, 1, 2, 5)), true)
		assert.eq(syntax.span.endsBefore(span(1, 1, 1, 5), span(1, 6, 1, 9)), true)
	end)

	suite:case("is false when the spans touch, overlap, or a comes after b", function(assert)
		assert.eq(syntax.span.endsBefore(span(1, 1, 1, 5), span(1, 5, 1, 9)), false)
		assert.eq(syntax.span.endsBefore(span(1, 1, 1, 7), span(1, 5, 1, 9)), false)
		assert.eq(syntax.span.endsBefore(span(2, 1, 2, 5), span(1, 1, 1, 5)), false)
	end)
end)

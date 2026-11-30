-- Comparing source spans, and finding the statements of a block that a span overlaps.

local syntax = require("@std/syntax")

local spans = {}

--- True when `a` ends before `b` begins. Spans that touch, where `a` ends exactly where `b` begins, don't count, so
--- callers treat them as overlapping.
function spans.endsBefore(a: syntax.Span, b: syntax.Span): boolean
	return a.endLine < b.beginLine or (a.endLine == b.beginLine and a.endColumn < b.beginColumn)
end

--- The statements in `block` that overlap `span`, in order. A block's statements are in source order, so a binary
--- search finds the first one that doesn't end before `span`, and the rest follow until one begins after it.
function spans.statementsOverlapping(block: syntax.CstStatBlock, span: syntax.Span): { syntax.CstStat }
	local statements = block.statements
	local low, high = 1, #statements + 1
	while low < high do
		local middle = (low + high) // 2
		if spans.endsBefore(statements[middle].location, span) then
			low = middle + 1
		else
			high = middle
		end
	end

	local overlapping = {}
	for index = low, #statements do
		local statement = statements[index]
		if spans.endsBefore(span, statement.location) then
			break
		end
		table.insert(overlapping, statement)
	end
	return overlapping
end

return table.freeze(spans)

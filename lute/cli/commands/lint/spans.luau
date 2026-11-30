local syntax = require("@std/syntax")

local spans = {}

function spans.endsBefore(a: syntax.Span, b: syntax.Span): boolean
	return a.endLine < b.beginLine or (a.endLine == b.beginLine and a.endColumn < b.beginColumn)
end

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

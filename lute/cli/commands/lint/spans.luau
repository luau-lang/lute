local syntax = require("@std/syntax")

local spans = {}

function spans.statementsOverlapping(block: syntax.CstStatBlock, span: syntax.Span): (number, number)
	local statements = block.statements
	local low, high = 1, #statements + 1
	while low < high do
		local middle = (low + high) // 2
		if syntax.span.endsBefore(statements[middle].location, span) then
			low = middle + 1
		else
			high = middle
		end
	end

	local last = low - 1
	while last < #statements and not syntax.span.endsBefore(span, statements[last + 1].location) do
		last += 1
	end
	return low, last
end

return table.freeze(spans)

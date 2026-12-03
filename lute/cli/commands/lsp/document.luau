--!strict
local luau = require("@lute/luau")
local protocol = require("./protocol")
local types = require("./types")

export type Document = {
	uri: string,
	path: string,
	text: string,
	version: number?,
	lines: { number },
	analysisLines: { number },
}

local document = {}

function document.new(uri: string, path: string, text: string, version: number?): Document
	local lines = { 0 }
	local cursor = 1
	while true do
		local newline = text:find("[\r\n]", cursor)
		if not newline then
			break
		end
		cursor = newline + (if text:sub(newline, newline + 1) == "\r\n" then 2 else 1)
		table.insert(lines, cursor - 1)
	end
	-- Luau's lexer advances its line counter on LF; LSP also accepts lone CR.
	local analysisLines = { 0 }
	for index in text:gmatch("()\n") do
		table.insert(analysisLines, index)
	end
	return { uri = uri, path = path, text = text, version = version, lines = lines, analysisLines = analysisLines }
end

local function lineAt(lines: { number }, offset: number): number
	local first, last = 1, #lines
	while first < last do
		local middle = math.ceil((first + last) / 2)
		if lines[middle] <= offset then
			first = middle
		else
			last = middle - 1
		end
	end
	return first - 1
end

local function lineBounds(doc: Document, line: number): (number, number)
	local start = doc.lines[line + 1]
	if not start then
		protocol.fail(-32602, "Position is outside the document")
	end
	local finish = if doc.lines[line + 2] then doc.lines[line + 2] - 1 else #doc.text
	if finish > start and doc.text:sub(finish, finish) == "\r" then
		finish -= 1
	end
	return start, finish
end

-- Tolerate invalid bytes in source files while never splitting valid UTF-8.
local function characterWidth(text: string, offset: number): (number, number)
	local byte = string.byte(text, offset + 1)
	local width = if byte >= 0xF0 and byte <= 0xF4
		then 4
		elseif byte >= 0xE0 and byte <= 0xEF then 3
		elseif byte >= 0xC2 and byte <= 0xDF then 2
		else 1
	for index = 2, width do
		local continuation = string.byte(text, offset + index)
		if not continuation or continuation < 0x80 or continuation > 0xBF then
			return 1, 1
		end
	end
	return width, if width == 4 then 2 else 1
end

function document.offset(doc: Document, position: types.Position): number
	local start, finish = lineBounds(doc, position.line)
	local offset = start
	local characters = 0
	while offset < finish and characters < position.character do
		local bytes, units = characterWidth(doc.text, offset)
		if characters + units > position.character then
			return protocol.fail(-32602, "Position splits a UTF-16 surrogate pair")
		end
		offset += bytes
		characters += units
	end
	return offset
end

function document.toAnalysis(doc: Document, position: types.Position): luau.position
	local offset = document.offset(doc, position)
	local line = lineAt(doc.analysisLines, offset)
	return { line = line, column = offset - doc.analysisLines[line + 1] }
end

function document.fromAnalysis(doc: Document, position: luau.position): types.Position
	local analysisLine = math.min(position.line, #doc.analysisLines - 1)
	local analysisStart = doc.analysisLines[analysisLine + 1]
	local analysisEnd = if doc.analysisLines[analysisLine + 2]
		then doc.analysisLines[analysisLine + 2] - 1
		else #doc.text
	local rawOffset = math.min(analysisStart + position.column, analysisEnd)
	local line = lineAt(doc.lines, rawOffset)
	local start, finish = lineBounds(doc, line)
	local target = math.min(rawOffset, finish)
	local offset = start
	local characters = 0
	while offset < target do
		local bytes, units = characterWidth(doc.text, offset)
		if offset + bytes > target then
			break
		end
		offset += bytes
		characters += units
	end
	return { line = line, character = characters }
end

function document.range(doc: Document, range: luau.range): types.Range
	return { start = document.fromAnalysis(doc, range.begin), ["end"] = document.fromAnalysis(doc, range["end"]) }
end

function document.change(doc: Document, changes: { types.TextChange }, version: number): Document
	if doc.version and version <= doc.version then
		return doc
	end
	local updated = doc
	for _, change in changes do
		local text = change.text
		if change.range then
			local start = document.offset(updated, change.range.start)
			local finish = document.offset(updated, change.range["end"])
			if start > finish then
				return protocol.fail(-32602, "Edit range is reversed")
			end
			text = updated.text:sub(1, start) .. text .. updated.text:sub(finish + 1)
		end
		updated = document.new(doc.uri, doc.path, text, version)
	end
	return document.new(doc.uri, doc.path, updated.text, version)
end

return table.freeze(document)

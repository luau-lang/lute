--!strict
local json = require("@std/json")
local types = require("./types")

local MAX_HEADER_BYTES = 8192
local MAX_CONTENT_BYTES = 16 * 1024 * 1024

export type Stream = { read: () -> string?, write: (unknown) -> () }

local function contentLength(header: string): number
	local length: number? = nil
	for line in (header .. "\r\n"):gmatch("(.-)\r\n") do
		local name, value = line:match("^([^:]+):%s*(.-)%s*$")
		assert(name and value, "Malformed LSP header")
		if string.lower(name) == "content-length" then
			assert(length == nil, "Duplicate Content-Length header")
			assert(value:match("^%d+$"), "Invalid Content-Length header")
			length = tonumber(value)
			assert(length and length <= MAX_CONTENT_BYTES, "LSP message exceeds the size limit")
		end
	end
	return assert(length, "Missing Content-Length header")
end

local function new(reader: types.Reader, writer: types.Writer): Stream
	local buffered = ""

	local function read(): string?
		local headerEnd = buffered:find("\r\n\r\n", 1, true)
		while not headerEnd do
			assert(#buffered <= MAX_HEADER_BYTES, "LSP header exceeds the size limit")
			local chunk = reader()
			if chunk == nil or chunk == "" then
				assert(buffered == "", "Unexpected EOF in LSP header")
				return nil
			end
			buffered ..= chunk
			headerEnd = buffered:find("\r\n\r\n", 1, true)
		end
		local endOfHeader = assert(headerEnd)
		assert(endOfHeader <= MAX_HEADER_BYTES, "LSP header exceeds the size limit")
		local length = contentLength(buffered:sub(1, endOfHeader - 1))
		buffered = buffered:sub(endOfHeader + 4)
		while #buffered < length do
			local chunk = reader()
			assert(chunk and chunk ~= "", "Unexpected EOF in LSP body")
			buffered ..= chunk
		end
		local body = buffered:sub(1, length)
		buffered = buffered:sub(length + 1)
		return body
	end

	local function write(message: unknown)
		-- Typed protocol records become JSON only at the transport boundary.
		local body = json.serialize(message :: json.Value)
		writer(`Content-Length: {#body}\r\n\r\n{body}`)
	end

	return { read = read, write = write }
end

return table.freeze({ new = new })

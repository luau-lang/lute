--!strict
local protocol = require("./protocol")

local function decode(value: string): string
	local pieces: { string } = {}
	local cursor = 1
	while true do
		local escape = value:find("%", cursor, true)
		if not escape then
			table.insert(pieces, value:sub(cursor))
			break
		end
		table.insert(pieces, value:sub(cursor, escape - 1))
		local hex = value:sub(escape + 1, escape + 2)
		if not hex:match("^%x%x$") then
			return protocol.fail(-32602, "Invalid percent escape in file URI")
		end
		table.insert(pieces, string.char(tonumber(hex, 16) :: number))
		cursor = escape + 3
	end
	local result = table.concat(pieces)
	if result:find("\0", 1, true) then
		return protocol.fail(-32602, "File URIs must not contain NUL bytes")
	end
	return result
end

local function toPath(value: string): string
	local scheme, authority, encoded = value:match("^([%a]+)://([^/]*)(/.*)$")
	if not scheme or scheme:lower() ~= "file" or not authority or not encoded or encoded:find("[?#]") then
		return protocol.fail(-32602, "Expected an absolute file URI")
	end
	local result = decode(encoded)
	if result:match("^/%a:/") then
		result = result:sub(2, 2):upper() .. result:sub(3)
	end
	if authority ~= "" and authority:lower() ~= "localhost" then
		if authority:find("[^%w%.%-]") then
			return protocol.fail(-32602, "Invalid file URI authority")
		end
		result = "//" .. authority .. result
	end
	return result
end

local function fromPath(value: string): string
	local normalized = value
	if value:match("^%a:[/\\]") or value:sub(1, 2) == "\\\\" then
		normalized = value:gsub("\\", "/")
	end
	local prefix = "file://"
	if normalized:match("^%a:/") then
		normalized = "/" .. normalized:sub(1, 1):upper() .. normalized:sub(2)
	elseif normalized:sub(1, 2) == "//" then
		normalized = normalized:sub(3)
	elseif normalized:sub(1, 1) ~= "/" then
		return protocol.fail(-32602, "Expected an absolute file path")
	end
	local encoded = normalized:gsub("[^%w%-%._~/:]", function(char)
		return string.format("%%%02X", string.byte(char))
	end)
	return prefix .. encoded
end

return table.freeze({ toPath = toPath, fromPath = fromPath })

--!strict
local json = require("@std/json")
local test = require("@std/test")
local transport = require("@commands/lsp/transport")
local types = require("@commands/lsp/types")

local function reader(source: string, size: number): types.Reader
	local cursor = 1
	return function(): string?
		if cursor > #source then
			return nil
		end
		local chunk = source:sub(cursor, cursor + size - 1)
		cursor += size
		return chunk
	end
end

test.suite("LspTransport", function(suite)
	suite:case("fragmentedAndCoalescedMessages", function(assert)
		local body = json.serialize({ jsonrpc = "2.0", id = 0, method = "😀" })
		local input = `content-length: {#body}\r\nContent-Type: application/vscode-jsonrpc; charset=utf-8\r\n\r\n{body}`
		input ..= "Content-Length: 2\r\n\r\n{}"
		for _, size in { 1, 2, 17, #input } do
			local stream = transport.new(reader(input, size), function() end)
			assert.eq(stream.read(), body)
			assert.eq(stream.read(), "{}")
			assert.eq(stream.read(), nil)
		end
	end)

	suite:case("writesByteLengthAndNullResults", function(assert)
		local written = ""
		local stream = transport.new(function()
			return nil
		end, function(chunk)
			written ..= chunk
		end)
		stream.write({ jsonrpc = "2.0", id = "é😀", result = json.null })
		local length = tonumber(written:match("^Content%-Length: (%d+)\r\n\r\n"))
		local split = written:find("\r\n\r\n", 1, true)
		assert.that(split ~= nil)
		local body = written:sub((split :: number) + 4)
		assert.eq(length, #body)
		local value = json.asObject(json.deserialize(body)) :: json.Object
		assert.eq(value.result, json.null)
		assert.eq(value.id, "é😀")
	end)

	suite:case("rejectsInvalidFramingAndTruncatedInput", function(assert)
		for _, input in
			{
				"Content-Length: 10\r\n\r\n{}",
				"Content-Length: 2\r\n",
				"Unknown: 2\r\n\r\n{}",
				"Content-Length: -1\r\n\r\n",
				"Content-Length: 1.5\r\n\r\n{}",
				"Content-Length: 2\r\nContent-Length: 2\r\n\r\n{}",
				"Content-Length: 999999999\r\n\r\n",
				string.rep("x", 8193),
			}
		do
			local stream = transport.new(reader(input, #input), function() end)
			assert.eq(pcall(stream.read), false)
		end
	end)

	suite:case("emptyInputEndsWithoutSpinning", function(assert)
		local calls = 0
		local stream = transport.new(function()
			calls += 1
			return ""
		end, function() end)
		assert.eq(stream.read(), nil)
		assert.eq(calls, 1)
	end)
end)

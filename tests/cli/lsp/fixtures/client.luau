--!strict
-- Sends separate chunks through a real OS pipe, allowing the server to read
-- and write more than once. stdout contains only protocol bytes.
local io = require("@lute/io")
local json = require("@std/json")
local path = require("@std/path")
local system = require("@std/system")
local task = require("@std/task")
local uri = require("@commands/lsp/uri")

local documentUri = uri.fromPath(path.format(path.join(system.tmpdir(), "lute-lsp-stdio.luau")))
local messages: { json.Value } = {
	{ jsonrpc = "2.0", id = 0, method = "initialize", params = json.object({}) },
	{ jsonrpc = "2.0", method = "initialized", params = json.object({}) },
	{
		jsonrpc = "2.0",
		method = "textDocument/didOpen",
		params = {
			textDocument = {
				uri = documentUri,
				languageId = "luau",
				version = 1,
				text = "local value = 42\nreturn value\n",
			},
		},
	},
	{
		jsonrpc = "2.0",
		id = "definition",
		method = "textDocument/definition",
		params = { textDocument = { uri = documentUri }, position = { line = 1, character = 8 } },
	},
	{ jsonrpc = "2.0", id = "shutdown", method = "shutdown" },
	{ jsonrpc = "2.0", method = "exit" },
}

for _, message in messages do
	local body = json.serialize(message)
	local frame = `Content-Length: {#body}\r\n\r\n{body}`
	io.write(frame:sub(1, 11))
	task.wait(0.01)
	io.write(frame:sub(12))
	task.wait(0.01)
end

--!strict
local fs = require("@std/fs")
local json = require("@std/json")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local test = require("@std/test")
local server = require("@commands/lsp/server")
local transport = require("@commands/lsp/transport")
local uri = require("@commands/lsp/uri")

local root = path.join(system.tmpdir(), "lute-lsp-protocol-tests")
local mainUri = uri.fromPath(path.format(path.join(root, "main file.luau")))
local dependencyUri = uri.fromPath(path.format(path.join(root, "dependency.luau")))

local function frame(message: unknown): string
	local body = json.serialize(message :: json.Value)
	return `Content-Length: {#body}\r\n\r\n{body}`
end

local function decode(output: string): { json.Object }
	local stream = transport.new(function()
		local chunk = output
		output = ""
		return chunk
	end, function() end)
	local messages: { json.Object } = {}
	while true do
		local body = stream.read()
		if not body then
			break
		end
		table.insert(messages, assert(json.asObject(json.deserialize(body))))
	end
	return messages
end

local function runRaw(input: string, chunkSize: number?): (number, { json.Object })
	local cursor = 1
	local size = chunkSize or #input
	local output = ""
	local code = server.serve(function()
		if cursor > #input then
			return nil
		end
		local chunk = input:sub(cursor, cursor + size - 1)
		cursor += size
		return chunk
	end, function(chunk)
		output ..= chunk
	end)
	return code, decode(output)
end

local function run(messages: { unknown }, chunkSize: number?): (number, { json.Object })
	local frames: { string } = {}
	for _, message in messages do
		table.insert(frames, frame(message))
	end
	return runRaw(table.concat(frames), chunkSize)
end

local function request(id: string | number, method: string, params: unknown?): unknown
	return { jsonrpc = "2.0", id = id, method = method, params = params }
end

local function notify(method: string, params: unknown?): unknown
	return { jsonrpc = "2.0", method = method, params = params }
end

local function opened(documentUri: string, text: string, version: number?): unknown
	return notify("textDocument/didOpen", {
		textDocument = { uri = documentUri, languageId = "luau", version = version or 1, text = text },
	})
end

local function at(documentUri: string, line: number, character: number): unknown
	return { textDocument = { uri = documentUri }, position = { line = line, character = character } }
end

local function session(messages: { unknown }, chunkSize: number?): { json.Object }
	local all = {
		request(
			"initialize",
			"initialize",
			{ rootUri = uri.fromPath(path.format(root)), capabilities = json.object({}) }
		),
		notify("initialized", json.object({})),
	}
	for _, message in messages do
		table.insert(all, message)
	end
	table.insert(all, request("shutdown", "shutdown"))
	table.insert(all, notify("exit"))
	local code, output = run(all, chunkSize)
	assert(code == 0)
	return output
end

local function response(output: { json.Object }, id: string | number): json.Object
	for _, message in output do
		if message.id == id then
			return message
		end
	end
	error(`Missing response {id}`)
end

local function object(value: json.Value): json.Object
	return assert(json.asObject(value))
end

local function array(value: json.Value): json.Array
	return assert(json.asArray(value))
end

local function publications(output: { json.Object }, documentUri: string): { json.Object }
	local result: { json.Object } = {}
	for _, message in output do
		if message.method == "textDocument/publishDiagnostics" then
			local params = object(message.params)
			if params.uri == documentUri then
				table.insert(result, params)
			end
		end
	end
	return result
end

test.suite("LspServer", function(suite)
	suite:case("lifecycleAndProtocolErrors", function(assert)
		local code, output = run({
			request(0, "textDocument/hover", json.object({})),
			request("init", "initialize", json.object({})),
			request(2, "initialize", json.object({})),
			request(3, "unknown/request", json.object({})),
			notify("unknown/notification", json.object({})),
			request(4, "textDocument/hover", {}), -- An array is not a params object.
			request(5, "shutdown"),
			request(6, "textDocument/hover", json.object({})),
			notify("exit"),
		}, 1)
		assert.eq(code, 0)
		assert.eq(#output, 7)
		assert.eq(object(response(output, 0).error).code, -32002)
		local capabilities = object(object(response(output, "init").result).capabilities)
		assert.eq(capabilities.definitionProvider, true)
		assert.eq(capabilities.positionEncoding, "utf-16")
		assert.eq(object(response(output, 2).error).code, -32600)
		assert.eq(object(response(output, 3).error).code, -32601)
		assert.eq(object(response(output, 4).error).code, -32602)
		assert.eq(response(output, 5).result, json.null)
		assert.eq(object(response(output, 6).error).code, -32600)
		local earlyExit = run({ notify("exit") })
		assert.eq(earlyExit, 1)
		local eof = run({ request(1, "initialize", json.object({})) })
		assert.eq(eof, 1)
	end)

	suite:case("malformedJsonAndRequestsDoNotPoisonNextMessage", function(assert)
		local invalid = "{not json"
		local code, output = runRaw(
			`Content-Length: {#invalid}\r\n\r\n{invalid}`
				.. frame({ jsonrpc = "1.0", id = 1, method = "initialize" })
				.. frame({ jsonrpc = "2.0", id = json.null, method = "initialize" })
				.. frame(request(2, "initialize", json.object({})))
				.. frame(request(3, "shutdown"))
				.. frame(notify("exit")),
			7
		)
		assert.eq(code, 0)
		assert.eq(object(output[1].error).code, -32700)
		assert.eq(output[1].id, json.null)
		assert.eq(object(output[2].error).code, -32600)
		assert.eq(object(output[3].error).code, -32600)
		assert.eq(response(output, 2).error, nil)
	end)

	suite:case("diagnosticsTrackEditsVersionsAndClose", function(assert)
		local output = session({
			opened(mainUri, "local value: number = 'bad'\nreturn value\n"),
			notify("textDocument/didChange", {
				textDocument = { uri = mainUri, version = 2 },
				contentChanges = {
					{
						range = { start = { line = 0, character = 22 }, ["end"] = { line = 0, character = 27 } },
						text = "42",
					},
				},
			}),
			notify(
				"textDocument/didChange",
				{ textDocument = { uri = mainUri, version = 1 }, contentChanges = { { text = "broken syntax !" } } }
			),
			request(1, "textDocument/hover", at(mainUri, 1, 8)),
			notify("textDocument/didClose", { textDocument = { uri = mainUri } }),
		}, 13)
		local diagnostics = publications(output, mainUri)
		assert.eq(#diagnostics, 3)
		assert.eq(diagnostics[1].version, 1)
		assert.eq(object(array(diagnostics[1].diagnostics)[1]).code, "TypeError")
		assert.eq(diagnostics[2].version, 2)
		assert.eq(#array(diagnostics[2].diagnostics), 0)
		assert.eq(#array(diagnostics[3].diagnostics), 0)
		assert.eq(object(object(response(output, 1).result).contents).value, "number")
	end)

	suite:case("dependentDiagnosticsUseUnsavedSources", function(assert)
		local output = session({
			opened(dependencyUri, "return {value = 42}\n"),
			opened(mainUri, "local dep = require('./dependency')\nlocal value: number = dep.value\nreturn value\n"),
			request("definition", "textDocument/definition", at(mainUri, 1, 28)),
			notify("textDocument/didChange", {
				textDocument = { uri = dependencyUri, version = 2 },
				contentChanges = { { text = "return {value = 'bad'}\n" } },
			}),
			request("hover", "textDocument/hover", at(mainUri, 1, 28)),
			notify("textDocument/didClose", { textDocument = { uri = dependencyUri } }),
		})
		local target = object(array(response(output, "definition").result)[1])
		assert.eq(target.uri, dependencyUri)
		assert.eq(object(object(target.range).start).character, 8)
		assert.eq(object(object(response(output, "hover").result).contents).value, "string")
		local diagnostics = publications(output, mainUri)
		assert.eq(#array(diagnostics[1].diagnostics), 0)
		assert.eq(object(array(diagnostics[2].diagnostics)[1]).code, "TypeError")
		assert.that(#array(diagnostics[3].diagnostics) > 0)
	end)

	suite:case("definitionsAndRangesUseUtf16", function(assert)
		local output = session({
			opened(mainUri, "local s = '😀'; local value = 1\nreturn value, s\n"),
			request("definition", "textDocument/definition", at(mainUri, 1, 9)),
			request("hover", "textDocument/hover", at(mainUri, 0, 23)),
		})
		local definition = object(array(response(output, "definition").result)[1])
		assert.eq(object(object(definition.range).start).character, 22)
		assert.eq(object(object(definition.range)["end"]).character, 27)
		local hover = object(response(output, "hover").result)
		assert.eq(object(object(hover.range).start).character, 22)
		assert.eq(object(hover.contents).value, "number")
	end)

	suite:case("completionsSymbolsSignaturesAndLocalRename", function(assert)
		local source =
			"local function greet(name: string, count: number): string return name end\nlocal object = {greet = greet, value = 42}\nobject.greet('hello', 2)\nobject.\n"
		local output = session({
			opened(mainUri, source),
			request("completion", "textDocument/completion", at(mainUri, 3, 7)),
			request("signature", "textDocument/signatureHelp", at(mainUri, 2, 22)),
			request("symbols", "textDocument/documentSymbol", { textDocument = { uri = mainUri } }),
			request("references", "textDocument/references", {
				textDocument = { uri = mainUri },
				position = { line = 0, character = 17 },
				context = { includeDeclaration = true },
			}),
			request(
				"rename",
				"textDocument/rename",
				{ textDocument = { uri = mainUri }, position = { line = 0, character = 17 }, newName = "welcome" }
			),
			request(
				"invalidRename",
				"textDocument/rename",
				{ textDocument = { uri = mainUri }, position = { line = 0, character = 17 }, newName = "end" }
			),
			request("prepare", "textDocument/prepareRename", at(mainUri, 0, 17)),
			request("highlight", "textDocument/documentHighlight", at(mainUri, 0, 17)),
		})
		local items = array(object(response(output, "completion").result).items)
		assert.eq(#items, 2)
		assert.eq(object(items[1]).label, "greet")
		assert.eq(object(items[2]).label, "value")
		assert.eq(object(response(output, "signature").result).activeParameter, 1)
		assert.eq(#array(response(output, "symbols").result), 2)
		assert.eq(#array(response(output, "references").result), 2)
		assert.eq(#array(object(object(response(output, "rename").result).changes)[mainUri]), 2)
		assert.eq(object(response(output, "invalidRename").error).code, -32602)
		assert.eq(object(response(output, "prepare").result).placeholder, "greet")
		assert.eq(#array(response(output, "highlight").result), 2)
	end)

	suite:case("embeddedDefinitionsOpenAsOrdinaryFiles", function(assert)
		local output = session({
			opened(mainUri, "local io = require('@std/io')\nio.write('hello')\n"),
			request("definition", "textDocument/definition", at(mainUri, 1, 4)),
			request("require", "textDocument/definition", at(mainUri, 0, 23)),
		})
		local target = object(array(response(output, "definition").result)[1])
		local targetUri = target.uri :: string
		assert.strContains(targetUri, "file://")
		assert.strContains(targetUri, "/lute-lsp/")
		assert.strContains(fs.readFileToString(uri.toPath(targetUri)), "function iolib.write")
		assert.eq(object(array(response(output, "require").result)[1]).uri, targetUri)
	end)

	suite:case("builtinLuauDefinitionsUseReadableDefinitionFiles", function(assert)
		local output = session({
			opened(mainUri, "return math.abs(-1)\n"),
			request("definition", "textDocument/definition", at(mainUri, 0, 13)),
		})
		local target = object(array(response(output, "definition").result)[1])
		local targetUri = target.uri :: string
		assert.strContains(targetUri, "/luau.d.luau")
		assert.strContains(fs.readFileToString(uri.toPath(targetUri)), "abs:")
	end)

	suite:case("registersFileWatchingWhenTheClientSupportsIt", function(assert)
		local code, output = run({
			request(
				"initialize",
				"initialize",
				{ capabilities = { workspace = { didChangeWatchedFiles = { dynamicRegistration = true } } } }
			),
			notify("initialized", json.object({})),
			{ jsonrpc = "2.0", id = "lute/watchFiles", result = json.null },
			notify("initialized", json.object({})),
			request("shutdown", "shutdown"),
			notify("exit"),
		})
		assert.eq(code, 0)
		assert.eq(#output, 3)
		local registration = response(output, "lute/watchFiles")
		assert.eq(registration.method, "client/registerCapability")
		local registrations = array(object(registration.params).registrations)
		assert.eq(object(registrations[1]).method, "workspace/didChangeWatchedFiles")
	end)

	suite:case("savedGlobalDefinitionsAreReloaded", function(assert)
		local directory = path.join(root, "global-definitions")
		fs.createDirectory(directory, { makeParents = true })
		local definitions = path.join(directory, "globals.d.luau")
		fs.writeStringToFile(
			path.join(directory, ".config.luau"),
			[[return {lute = {check = {definitions = {globals = "./globals.d.luau"}}}}]]
		)
		fs.writeStringToFile(definitions, "declare toolValue: number\n")
		local documentUri = uri.fromPath(path.format(path.join(directory, "main.luau")))
		local steps: { () -> unknown } = {
			function()
				return request("initialize", "initialize", { rootUri = uri.fromPath(path.format(directory)) })
			end,
			function()
				return opened(documentUri, "local value: number = toolValue\nreturn value\n")
			end,
			function()
				fs.writeStringToFile(definitions, "declare toolValue: string\n")
				return notify(
					"textDocument/didSave",
					{ textDocument = { uri = uri.fromPath(path.format(definitions)) } }
				)
			end,
			function()
				fs.writeStringToFile(definitions, "declare toolValue: number\n")
				return notify(
					"workspace/didChangeWatchedFiles",
					{ changes = { { uri = uri.fromPath(path.format(definitions)), type = 2 } } }
				)
			end,
			function()
				return request("shutdown", "shutdown")
			end,
			function()
				return notify("exit")
			end,
		}
		local index = 0
		local written = ""
		local ok, result = pcall(server.serve, function()
			index += 1
			return if steps[index] then frame(steps[index]()) else nil
		end, function(chunk: string)
			written ..= chunk
		end)
		fs.removeDirectory(directory, { recursive = true })
		assert.eq(ok, true)
		assert.eq(result, 0)
		local diagnostics = publications(decode(written), documentUri)
		assert.eq(#diagnostics, 3)
		assert.eq(#array(diagnostics[1].diagnostics), 0)
		assert.eq(object(array(diagnostics[2].diagnostics)[1]).code, "TypeError")
		assert.eq(#array(diagnostics[3].diagnostics), 0)
	end)

	suite:case("invalidNotificationsLeaveDocumentIntact", function(assert)
		local output = session({
			opened(mainUri, "local value = 1\nreturn value\n"),
			notify("textDocument/didChange", {
				textDocument = { uri = mainUri, version = 2 },
				contentChanges = {
					{ text = "replacement" },
					{
						text = "bad",
						range = { start = { line = 9, character = 0 }, ["end"] = { line = 9, character = 1 } },
					},
				},
			}),
			request("hover", "textDocument/hover", at(mainUri, 1, 8)),
			request("invalidPosition", "textDocument/hover", at(mainUri, 0, -1)),
			request("noSymbol", "textDocument/hover", at(mainUri, 1, 0)),
		})
		assert.eq(object(object(response(output, "hover").result).contents).value, "number")
		assert.eq(object(response(output, "invalidPosition").error).code, -32602)
		assert.eq(response(output, "noSymbol").result, json.null)
		local logs = 0
		for _, message in output do
			if message.method == "window/logMessage" then
				logs += 1
				assert.eq(message.id, nil)
			end
		end
		assert.eq(logs, 1)
	end)

	suite:case("cliHelpAndExitStatus", function(assert)
		local executable = path.format(process.execPath())
		local help = process.run({ executable, "lsp", "--help" })
		assert.eq(help.exitcode, 0)
		assert.strContains(help.stdout, "lute lsp")
		local eof = process.run({ executable, "lsp", "--stdio" }, { timeout = 5 })
		assert.eq(eof.exitcode, 1)
		assert.eq(eof.stdout, "")
		assert.eq(eof.stderr, "")
	end)

	suite:case("cliCommunicatesOverRealStdioPipes", function(assert)
		local executable = path.format(process.execPath())
		local client = path.format(path.resolve("tests/cli/lsp/fixtures/client.luau"))
		local function quote(value: string): string
			if system.win32 then
				return '"' .. value .. '"'
			end
			return "'" .. value:gsub("'", "'\\''") .. "'"
		end
		local result =
			process.system(`{quote(executable)} {quote(client)} | {quote(executable)} lsp --stdio`, { timeout = 10 })
		assert.eq(result.exitcode, 0)
		assert.eq(result.stderr, "")
		local output = decode(result.stdout)
		assert.eq(#output, 4)
		assert.eq(response(output, 0).error, nil)
		assert.eq(#array(response(output, "definition").result), 1)
		assert.eq(response(output, "shutdown").result, json.null)
	end)
end)

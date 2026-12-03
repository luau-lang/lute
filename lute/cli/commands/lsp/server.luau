--!strict
local json = require("@std/json")
local document = require("./document")
local protocol = require("./protocol")
local transport = require("./transport")
local types = require("./types")
local uri = require("./uri")
local workspace = require("./workspace")

local completionKinds: { [string]: number } =
	{ variable = 6, ["function"] = 3, property = 10, ["type"] = 25, keyword = 14, module = 9, string = 12 }
local symbolKinds: { [string]: number } = { variable = 13, ["function"] = 12, ["type"] = 26 }

local function documentUri(params: json.Object): string
	local identifier = protocol.object(params.textDocument, "textDocument")
	return protocol.string(identifier.uri, "textDocument.uri")
end

local function rootPath(params: json.Object): string?
	if params.rootUri ~= nil and params.rootUri ~= json.null then
		return uri.toPath(protocol.string(params.rootUri, "rootUri"))
	end
	if params.workspaceFolders ~= nil and params.workspaceFolders ~= json.null then
		local folders = protocol.array(params.workspaceFolders, "workspaceFolders")
		if folders[1] then
			return uri.toPath(
				protocol.string(protocol.object(folders[1], "workspaceFolder").uri, "workspaceFolder.uri")
			)
		end
	end
	if params.rootPath ~= nil and params.rootPath ~= json.null then
		return protocol.string(params.rootPath, "rootPath")
	end
	return nil
end

local function textChanges(value: json.Value): { types.TextChange }
	local changes: { types.TextChange } = {}
	for _, item in protocol.array(value, "contentChanges") do
		local change = protocol.object(item, "contentChange")
		local range = change.range
		table.insert(changes, {
			text = protocol.string(change.text, "contentChange.text"),
			range = if range ~= nil then protocol.range(range) else nil,
		})
	end
	return changes
end

local function supportsFileWatching(params: json.Object): boolean
	local capabilities = json.asObject(params.capabilities)
	local workspaceCapabilities = capabilities and json.asObject(capabilities.workspace)
	local watching = workspaceCapabilities and json.asObject(workspaceCapabilities.didChangeWatchedFiles)
	return watching ~= nil and watching.dynamicRegistration == true
end

local function requestResult(ws: workspace.Workspace, method: string, params: json.Object): unknown
	local supported = {
		["textDocument/definition"] = true,
		["textDocument/hover"] = true,
		["textDocument/completion"] = true,
		["textDocument/references"] = true,
		["textDocument/documentHighlight"] = true,
		["textDocument/prepareRename"] = true,
		["textDocument/rename"] = true,
		["textDocument/signatureHelp"] = true,
		["textDocument/documentSymbol"] = true,
	}
	if not supported[method] then
		return protocol.fail(-32601, `Method not found: {method}`)
	end
	local doc = workspace.get(ws, documentUri(params))
	local checker = ws.checker
	if method == "textDocument/documentSymbol" then
		local result: { types.DocumentSymbol } = {}
		for _, symbol in checker:symbols(doc.path) do
			table.insert(result, {
				name = symbol.name,
				kind = symbolKinds[symbol.kind],
				range = document.range(doc, symbol.range),
				selectionRange = document.range(doc, symbol.selection),
			})
		end
		return result
	end
	local position = document.toAnalysis(doc, protocol.position(params.position))
	if method == "textDocument/definition" then
		local result: { types.Location } = {}
		for _, location in checker:definition(doc.path, position) do
			table.insert(result, workspace.location(ws, location))
		end
		return result
	elseif method == "textDocument/hover" then
		local hover = checker:hover(doc.path, position)
		if not hover then
			return json.null
		end
		return {
			contents = { kind = "plaintext", value = hover.type },
			range = document.range(doc, hover.range),
		}
	elseif method == "textDocument/completion" then
		local items: { types.CompletionItem } = {}
		for _, item in checker:complete(doc.path, position) do
			table.insert(items, {
				label = item.label,
				kind = completionKinds[item.kind],
				detail = item.detail,
				deprecated = item.deprecated,
			})
		end
		return { isIncomplete = false, items = items }
	elseif method == "textDocument/references" or method == "textDocument/documentHighlight" then
		local includeDeclaration = true
		if method == "textDocument/references" then
			local context = protocol.object(params.context, "context")
			if type(context.includeDeclaration) ~= "boolean" then
				return protocol.fail(-32602, "context.includeDeclaration must be a boolean")
			end
			includeDeclaration = context.includeDeclaration
		end
		local locations: { types.Location } = {}
		local highlights: { types.Highlight } = {}
		for _, location in checker:references(doc.path, position, includeDeclaration) do
			if method == "textDocument/documentHighlight" then
				table.insert(highlights, { range = document.range(doc, location.range), kind = 1 })
			else
				table.insert(locations, workspace.location(ws, location))
			end
		end
		return if method == "textDocument/documentHighlight" then highlights else locations
	elseif method == "textDocument/prepareRename" then
		local binding = checker:localbinding(doc.path, position)
		return if binding then { range = document.range(doc, binding.range), placeholder = binding.name } else json.null
	elseif method == "textDocument/rename" then
		local newName = protocol.string(params.newName, "newName")
		local ok, locations = pcall(function()
			return checker:rename(doc.path, position, newName)
		end)
		if not ok then
			return protocol.fail(-32602, tostring(locations))
		end
		local edits: { types.TextEdit } = {}
		for _, location in locations do
			table.insert(edits, { range = document.range(doc, location.range), newText = newName })
		end
		return { changes = { [doc.uri] = edits } }
	elseif method == "textDocument/signatureHelp" then
		local signatures: { types.Signature } = {}
		local activeParameter = 0
		for _, signature in checker:signatures(doc.path, position) do
			local parameters: { types.Parameter } = {}
			for _, label in signature.parameters do
				table.insert(parameters, { label = label })
			end
			table.insert(
				signatures,
				{ label = signature.label, parameters = parameters, activeParameter = signature.activeparameter }
			)
			if #signatures == 1 then
				activeParameter = signature.activeparameter
			end
		end
		return if #signatures == 0
			then json.null
			else { signatures = signatures, activeSignature = 0, activeParameter = activeParameter }
	end
	return json.null
end

local function affectsGlobals(module: string): boolean
	return module:match("/%.config%.luau$") ~= nil
		or module:match("/%.luaurc$") ~= nil
		or module:match("%.d%.luau$") ~= nil
		or module:match("%.d%.lua$") ~= nil
end

local function notification(ws: workspace.Workspace, method: string, params: json.Object): boolean
	if method == "textDocument/didOpen" then
		local doc = protocol.object(params.textDocument, "textDocument")
		workspace.open(
			ws,
			protocol.string(doc.uri, "uri"),
			protocol.string(doc.text, "text"),
			protocol.integer(doc.version, "version")
		)
	elseif method == "textDocument/didChange" then
		local doc = protocol.object(params.textDocument, "textDocument")
		return workspace.change(
			ws,
			protocol.string(doc.uri, "uri"),
			textChanges(params.contentChanges),
			protocol.integer(doc.version, "version")
		)
	elseif method == "textDocument/didClose" then
		workspace.close(ws, documentUri(params))
	elseif method == "textDocument/didSave" then
		local module = workspace.modulePath(ws, documentUri(params))
		if affectsGlobals(module) then
			workspace.reload(ws)
		else
			ws.checker:invalidate(module)
		end
	elseif method == "workspace/didChangeWatchedFiles" then
		local reload = false
		for _, value in protocol.array(params.changes, "changes") do
			local change = protocol.object(value, "change")
			local module = workspace.modulePath(ws, protocol.string(change.uri, "uri"))
			if affectsGlobals(module) then
				reload = true
			else
				ws.checker:invalidate(module)
			end
		end
		if reload then
			workspace.reload(ws)
		end
	elseif method == "workspace/didChangeConfiguration" then
		workspace.reload(ws)
	else
		return false
	end
	return true
end

-- Transport-independent entry point, shared by the CLI and protocol tests.
-- EOF/exit without shutdown returns 1; a completed shutdown returns 0.
local function serve(reader: types.Reader, writer: types.Writer): number
	local stream = transport.new(reader, writer)
	local ws: workspace.Workspace? = nil
	local shutdown = false
	local initialized = false
	local watchFiles = false
	while true do
		local body = stream.read()
		if body == nil then
			return if shutdown then 0 else 1
		end
		local parsed, value = pcall(json.deserialize, body)
		if not parsed then
			stream.write(protocol.errorResponse(nil, -32700, "Parse error"))
			continue
		end
		local incoming = json.asObject(value)
		if
			incoming
			and incoming.jsonrpc == "2.0"
			and incoming.method == nil
			and incoming.id ~= nil
			and (incoming.result ~= nil or incoming.error ~= nil)
		then
			-- Responses to client/registerCapability never receive a response.
			continue
		end
		local valid, request = pcall(protocol.request, value)
		if not valid then
			stream.write(protocol.errorResponse(nil, -32600, "Invalid Request"))
			continue
		end
		if request.method == "exit" and request.id == nil then
			return if shutdown then 0 else 1
		end
		local ok, result = pcall(function(): unknown
			if request.method == "initialize" and request.id ~= nil then
				if ws or shutdown then
					return protocol.fail(-32600, "Server has already been initialized")
				end
				local params = protocol.object(request.params, "params")
				ws = workspace.new(rootPath(params))
				watchFiles = supportsFileWatching(params)
				return {
					serverInfo = { name = "lute" },
					capabilities = {
						positionEncoding = "utf-16",
						textDocumentSync = { openClose = true, change = 2, save = { includeText = false } },
						definitionProvider = true,
						hoverProvider = true,
						completionProvider = { triggerCharacters = { ".", ":" }, resolveProvider = false },
						referencesProvider = true,
						documentHighlightProvider = true,
						renameProvider = { prepareProvider = true },
						documentSymbolProvider = true,
						signatureHelpProvider = { triggerCharacters = { "(", "," }, retriggerCharacters = { "," } },
					},
				}
			end
			local active = ws
			if not active then
				return protocol.fail(-32002, "Server not initialized")
			end
			if shutdown then
				return protocol.fail(-32600, "Server has shut down")
			end
			if request.method == "shutdown" and request.id ~= nil then
				shutdown = true
				return json.null
			end
			local params = if request.params == nil then json.object({}) else protocol.object(request.params, "params")
			if request.id == nil then
				if request.method == "initialized" and not initialized then
					initialized = true
					if watchFiles then
						stream.write({
							jsonrpc = "2.0",
							id = "lute/watchFiles",
							method = "client/registerCapability",
							params = {
								registrations = {
									{
										id = "lute/watchFiles",
										method = "workspace/didChangeWatchedFiles",
										registerOptions = {
											watchers = {
												{ globPattern = "**/*.luau", kind = 7 },
												{ globPattern = "**/*.lua", kind = 7 },
												{ globPattern = "**/.luaurc", kind = 7 },
											},
										},
									},
								},
							},
						})
					end
					return json.null
				end
				if notification(active, request.method, params) then
					for _, update in workspace.diagnostics(active) do
						stream.write({ jsonrpc = "2.0", method = "textDocument/publishDiagnostics", params = update })
					end
				end
				return json.null
			end
			return requestResult(active, request.method, params)
		end)
		if request.id ~= nil then
			if ok then
				stream.write({ jsonrpc = "2.0", id = request.id, result = if result == nil then json.null else result })
			else
				local failure = protocol.asError(result)
				stream.write(protocol.errorResponse(request.id, failure.code, failure.message))
			end
		elseif not ok and ws and not shutdown then
			local message = protocol.asError(result).message
			stream.write({ jsonrpc = "2.0", method = "window/logMessage", params = { type = 1, message = message } })
		end
	end
end

return table.freeze({ serve = serve })

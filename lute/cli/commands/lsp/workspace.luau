--!strict
local crypto = require("@lute/crypto")
local luau = require("@lute/luau")
local path = require("@std/path")
local system = require("@std/system")
local document = require("./document")
local protocol = require("./protocol")
local sourcecache = require("./sourcecache")
local types = require("./types")
local uri = require("./uri")

export type Workspace = {
	checker: luau.typechecker,
	rootPath: string?,
	documents: { [string]: document.Document },
	embeddedUris: { [string]: string },
	embeddedPaths: { [string]: string },
	published: { [string]: boolean },
}

local workspace = {}

local function normalize(value: string): string
	local result = path.format(path.normalize(value))
	return if system.win32 then (result:gsub("\\", "/")) else result
end

function workspace.new(rootPath: string?): Workspace
	return {
		checker = luau.typechecker({ rootpath = rootPath }),
		rootPath = rootPath,
		documents = {},
		embeddedUris = {},
		embeddedPaths = {},
		published = {},
	}
end

function workspace.modulePath(ws: Workspace, documentUri: string): string
	local resolved = normalize(uri.toPath(documentUri))
	return ws.embeddedPaths[resolved] or resolved
end

function workspace.moduleUri(ws: Workspace, module: string): string
	if ws.documents[module] then
		return ws.documents[module].uri
	end
	if module:sub(1, 1) ~= "@" then
		return uri.fromPath(module)
	end
	if ws.embeddedUris[module] then
		return ws.embeddedUris[module]
	end
	local source = ws.checker:source(module)
	if not source then
		return protocol.fail(-32603, `Source is unavailable for {module}`)
	end
	-- Standard LSP clients can open file URIs without an extension-specific
	-- content provider. Materialize embedded sources in a content-addressed cache.
	local digest = crypto.digest(crypto.hash.sha256, source)
	local hex: { string } = {}
	for index = 0, buffer.len(digest) - 1 do
		table.insert(hex, string.format("%02x", buffer.readu8(digest, index)))
	end
	local filename = if module == "@luau" then "luau.d.luau" else module:sub(2)
	local target = path.join(system.tmpdir(), "lute-lsp", table.concat(hex), filename)
	sourcecache.write(target, source)
	local resolved = normalize(path.format(target))
	local result = uri.fromPath(resolved)
	ws.embeddedUris[module] = result
	ws.embeddedPaths[resolved] = module
	return result
end

function workspace.get(ws: Workspace, documentUri: string): document.Document
	local module = workspace.modulePath(ws, documentUri)
	if ws.documents[module] then
		return ws.documents[module]
	end
	local source = ws.checker:source(module)
	if not source then
		return protocol.fail(-32602, `Cannot read {documentUri}`)
	end
	return document.new(documentUri, module, source, nil)
end

function workspace.open(ws: Workspace, documentUri: string, text: string, version: number)
	local module = workspace.modulePath(ws, documentUri)
	local existing = ws.documents[module]
	if existing and existing.version and version <= existing.version then
		return
	end
	ws.checker:setsource(module, text)
	ws.documents[module] = document.new(documentUri, module, text, version)
end

function workspace.change(ws: Workspace, documentUri: string, changes: { types.TextChange }, version: number): boolean
	local module = workspace.modulePath(ws, documentUri)
	local current = ws.documents[module]
	if not current then
		return protocol.fail(-32602, "Cannot change a document that is not open")
	end
	local updated = document.change(current, changes, version)
	if current == updated then
		return false
	end
	ws.checker:setsource(module, updated.text)
	ws.documents[module] = updated
	return true
end

function workspace.close(ws: Workspace, documentUri: string)
	local module = workspace.modulePath(ws, documentUri)
	if ws.documents[module] then
		ws.checker:setsource(module, nil)
		ws.documents[module] = nil
	end
end

function workspace.reload(ws: Workspace)
	local checker = luau.typechecker({ rootpath = ws.rootPath })
	for module, doc in ws.documents do
		checker:setsource(module, doc.text)
	end
	ws.checker = checker
end

function workspace.location(ws: Workspace, location: luau.location): types.Location
	local documentUri = workspace.moduleUri(ws, location.module)
	local doc = workspace.get(ws, documentUri)
	return { uri = documentUri, range = document.range(doc, location.range) }
end

function workspace.diagnostics(ws: Workspace): { types.PublishedDiagnostics }
	local grouped: { [string]: types.PublishedDiagnostics } = {}
	local seen: { [string]: boolean } = {}
	for _, doc in ws.documents do
		grouped[doc.uri] = { uri = doc.uri, version = doc.version, diagnostics = {} }
	end
	for module in ws.documents do
		for _, diagnostic in ws.checker:check(module) do
			local location = workspace.location(ws, diagnostic)
			local group: types.PublishedDiagnostics = grouped[location.uri] or { uri = location.uri, diagnostics = {} }
			grouped[location.uri] = group
			local key =
				`{location.uri}:{diagnostic.range.begin.line}:{diagnostic.range.begin.column}:{diagnostic.code}:{diagnostic.message}`
			if not seen[key] then
				seen[key] = true
				table.insert(group.diagnostics, {
					range = location.range,
					message = diagnostic.message,
					code = diagnostic.code,
					severity = if diagnostic.severity == "warning" then 2 else 1,
					source = "lute",
				})
			end
		end
	end
	local updates: { types.PublishedDiagnostics } = {}
	for documentUri in ws.published do
		if not grouped[documentUri] then
			table.insert(updates, { uri = documentUri, diagnostics = {} })
		end
	end
	ws.published = {}
	for documentUri, group in grouped do
		ws.published[documentUri] = true
		table.insert(updates, group)
	end
	table.sort(updates, function(a: types.PublishedDiagnostics, b: types.PublishedDiagnostics)
		return a.uri < b.uri
	end)
	return updates
end

return table.freeze(workspace)

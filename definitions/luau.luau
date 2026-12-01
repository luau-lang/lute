-- lute-lint-global-ignore(unused_variable)

local luau = {}

--- Compiled Luau bytecode produced by `luau.compile`.
export type Bytecode = { bytecode: string }

--- Compiles Luau `source` to bytecode.
function luau.compile(source: string): Bytecode
	error("not implemented")
end

--- Loads `bytecode` into a callable function. `chunkname` names the chunk for error messages. An optional `env` table can override the global environment.
function luau.load(bytecode: Bytecode, chunkname: string, env: { [any]: any }?): (...any) -> ...any
	error("not implemented")
end

--- Resolves the require path `path` relative to `fromchunkname`, returning the absolute path.
function luau.resolveModule(path: string, fromchunkname: string): string
	error("not implemented")
end

--- A resolved Luau type, as returned by `typeofModule`.
export type Type = {
	tag: "nil"
		| "unknown"
		| "never"
		| "any"
		| "boolean"
		| "number"
		| "string"
		| "buffer"
		| "thread"
		| "singleton"
		| "negation"
		| "union"
		| "intersection"
		| "table"
		| "function"
		| "extern"
		| "generic",

	-- for singleton type
	value: string | boolean | nil,

	-- for negation type
	inner: Type,

	-- for union and intersection types
	components: { Type },

	-- for table type
	properties: { [string]: { read: Type?, write: Type? } },
	indexer: { index: Type }?, -- TODO: add readresult and writeresult
	-- TODO: readindexer: { index: type, result: type } }?,
	-- TODO: writeindexer: { index: type, result: type } }?,
	metatable: Type?,

	-- for function type
	parameters: TypePack,
	argnames: { string? },
	returns: TypePack,
	generics: { Type },
	genericpacks: { TypePack },

	-- for extern type
	-- 'properties', 'metatable' are shared with table type
	parent: Type?,

	-- for generic type
	name: string,
	ispack: boolean,
}

--- A resolved Luau type pack, as returned by `typeofModule`.
export type TypePack = {
	tag: "typepack" | "variadic" | "generic",
	head: { Type }?,
	tail: TypePack?,

	-- for variadic type packs
	type: Type,
	hidden: boolean,

	-- for generic type packs
	name: string,
	ispack: boolean,
}

--- Returns the type pack representing the return types of the module at `modulepath`, or `nil` if unavailable.
function luau.typeofModule(modulepath: string): TypePack?
	error("not implemented")
end

--- A zero-based source position. Columns count UTF-8 bytes, as in the Luau AST.
export type position = { line: number, column: number }
--- A half-open source range (the end position is excluded).
export type range = { begin: position, ["end"]: position }
export type location = { module: string, range: range }
export type diagnostic = {
	module: string,
	range: range,
	message: string,
	code: string,
	severity: "error" | "warning",
}
export type hover = { type: string, range: range }
export type binding = { name: string, range: range }
export type completion = {
	label: string,
	kind: "variable" | "function" | "property" | "type" | "keyword" | "module" | "string",
	detail: string,
	deprecated: boolean,
}
export type symbol = { name: string, kind: "variable" | "function" | "type", range: range, selection: range }
export type signature = { label: string, parameters: { string }, activeparameter: number }
export type typecheckeroptions = { rootpath: string?, configpath: string? }

--- A persistent analysis session. Results are snapshots and remain valid after edits.
--- Paths are absolute or relative to the current directory; embedded modules use @std/... or @lute/....
export type typechecker = {
	--- Overrides a module's source, invalidating its dependents. Pass nil to read it from disk again.
	setsource: (self: typechecker, path: string, source: string?) -> (),
	--- Invalidates cached analysis after a filesystem change. Open source overrides take precedence over disk.
	invalidate: (self: typechecker, path: string) -> (),
	--- Reads the effective source, including overrides and embedded library modules.
	source: (self: typechecker, path: string) -> string?,
	--- Checks a module and its dependencies; returns this module's diagnostics and configuration errors.
	check: (self: typechecker, path: string) -> { diagnostic },
	hover: (self: typechecker, path: string, position: position) -> hover?,
	definition: (self: typechecker, path: string, position: position) -> { location },
	complete: (self: typechecker, path: string, position: position) -> { completion },
	--- Finds references to a local binding, respecting shadowing and imported type prefixes.
	references: (self: typechecker, path: string, position: position, includedeclaration: boolean?) -> { location },
	localbinding: (self: typechecker, path: string, position: position) -> binding?,
	--- Returns local binding occurrences to edit. Rejects invalid identifiers and conflicting names.
	rename: (self: typechecker, path: string, position: position, newname: string) -> { location },
	symbols: (self: typechecker, path: string) -> { symbol },
	signatures: (self: typechecker, path: string, position: position) -> { signature },
}

--- Creates a typechecker using Lute's builtins, require resolution, and project configuration.
--- rootpath selects where to search for lute.check.definitions; configpath explicitly selects its config file.
function luau.typechecker(options: typecheckeroptions?): typechecker
	error("not implemented")
end

return luau

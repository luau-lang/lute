--!strict
local cli = require("@batteries/cli")
local io = require("@lute/io")
local process = require("@lute/process")
local server = require("@self/server")

local function main(...: string)
	local args = cli.parser()
	args:add("help", "flag", { help = "Show help", aliases = { "h" } })
	args:add("stdio", "flag", { help = "Use standard input/output (the default transport)" })
	args:parse({ ... })
	if args:has("help") then
		print(args:usage("lute lsp"))
		print("\nStarts the Lute language server over stdio.\n")
		print(args:help())
		return
	end
	local function read(): string?
		local ok, chunk = pcall(io.read)
		if ok then
			return chunk
		end
		if tostring(chunk):find("end of file", 1, true) then
			return nil
		end
		error(chunk, 0)
	end
	local ok, result = pcall(server.serve, read, io.write)
	if not ok then
		io.ewrite(`lute lsp: {tostring(result)}\n`)
		process.exit(1)
	end
	process.exit(result)
end

main(...)

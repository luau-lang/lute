--!strict
local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@lute/process")

local nextTemporary = 0

local function ensureDirectory(directory: string)
	if fs.exists(directory) then
		return
	end
	local parent = path.dirname(directory)
	if parent ~= directory then
		ensureDirectory(parent)
	end
	local ok, message = pcall(fs.createDirectory, directory, nil)
	-- Another server may have created the same content-addressed directory.
	if not ok and not (fs.exists(directory) and fs.type(directory) == "dir") then
		error(message, 0)
	end
end

local function write(target: path.Pathlike, source: string)
	ensureDirectory(path.dirname(target))
	local temporary = ""
	local handle: fs.File? = nil
	repeat
		nextTemporary += 1
		temporary = `{path.format(target)}.tmp-{process.pid()}-{nextTemporary}`
		local ok, result = pcall(fs.open, temporary, "x")
		if ok then
			handle = result
		elseif not fs.exists(temporary) then
			error(result, 0)
		end
	until handle ~= nil
	local file = assert(handle)
	local closed = false
	local ok, message = pcall(function()
		fs.write(file, source)
		fs.close(file)
		closed = true
		-- Publish a complete file atomically, even if multiple servers navigate
		-- to the same embedded module at once.
		fs.move(temporary, target)
	end)
	if not ok then
		if not closed then
			pcall(fs.close, file)
		end
		pcall(fs.remove, temporary)
		error(message, 0)
	end
end

return table.freeze({ write = write })

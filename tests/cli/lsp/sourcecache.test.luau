--!strict
local fs = require("@std/fs")
local path = require("@std/path")
local system = require("@std/system")
local task = require("@std/task")
local test = require("@std/test")
local sourcecache = require("@commands/lsp/sourcecache")

test.suite("LspSourceCache", function(suite)
	suite:case("concurrentWritersPublishCompleteFiles", function(assert)
		local directory = path.join(system.tmpdir(), "lute-lsp-cache-tests")
		local target = path.join(directory, "nested", "source.luau")
		local source = string.rep("return 'source'\n", 5000)
		local finished = 0
		local failures: { string } = {}
		for _ = 1, 4 do
			task.spawn(function()
				local ok, message = pcall(function()
					sourcecache.write(target, source)
					if fs.readFileToString(target) ~= source then
						error("Observed an incomplete source file")
					end
				end)
				if not ok then
					table.insert(failures, tostring(message))
				end
				finished += 1
			end)
		end
		while finished < 4 do
			task.wait()
		end
		local contents = fs.readFileToString(target)
		fs.removeDirectory(directory, { recursive = true })
		assert.eq(#failures, 0, table.concat(failures, "\n"))
		assert.eq(contents, source)
	end)
end)

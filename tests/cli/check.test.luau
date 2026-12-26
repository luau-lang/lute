local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local test = require("@std/test")

local lutePath = path.format(process.execPath())

test.suite("LuteTypeCheck", function(suite)
	suite:case("usesNewSolver", function(assert)
		local testFilePath = path.format(path.join("tests", "src", "staticrequires", "newsolver.luau"))

		local result = process.run({ lutePath, "check", testFilePath })
		assert.eq(result.exitcode, 0)
	end)

	suite:case("threadCount", function(assert)
		local testFilePath = path.format(path.join("tests", "src", "staticrequires", "newsolver.luau"))

		local result = process.run({ lutePath, "check", "-j1", testFilePath })
		assert.eq(result.exitcode, 0)
	end)

	suite:case("invalidThreadCount", function(assert)
		local testFilePath = path.format(path.join("tests", "src", "staticrequires", "newsolver.luau"))

		for _, flag in { "-j", "-j0", "-j-1", "-jfour", "-j4x" } do
			local result = process.run({ lutePath, "check", flag, testFilePath })
			assert.eq(result.exitcode, 1)
			assert.strContains(result.stderr, "expects a positive thread count")
		end
	end)

	suite:case("reportsRequiredFileOnceWhenAlsoPassedByRelativePath", function(assert)
		local dir = path.join(system.tmpdir(), "lute-check-required-file-once")
		fs.createDirectory(dir, { makeParents = true })
		fs.writeStringToFile(path.join(dir, "main.luau"), 'local dep = require("./dep")\nreturn dep\n')
		fs.writeStringToFile(path.join(dir, "dep.luau"), "local x: string = 1\nreturn x\n")

		local result = process.run({ lutePath, "check", "main.luau", "dep.luau" }, { cwd = path.format(dir) })
		fs.removeDirectory(dir, { recursive = true })

		assert.eq(result.exitcode, 1)

		local _, errorCount = string.gsub(result.stdout, "TypeError", "")
		assert.eq(errorCount, 1)
	end)
end)

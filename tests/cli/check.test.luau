local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local test = require("@std/test")

local lutePath = path.format(process.execPath())
local workdir = path.join(system.tmpdir(), "lute-check-large-definitions")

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

	suite:case("largeDefinitionFile", function(assert)
		if fs.exists(workdir) then
			fs.removeDirectory(workdir, { recursive = true })
		end
		fs.createDirectory(workdir)

		-- Each property contributes a distinct table type to the exported graph.
		local fields = { "declare large: {" }
		for i = 1, 11000 do
			table.insert(fields, string.format("\tp%d: { value: number },", i))
		end
		table.insert(fields, "}")
		fs.writeStringToFile(path.join(workdir, "large.d.luau"), table.concat(fields, "\n"))
		fs.writeStringToFile(
			path.join(workdir, ".config.luau"),
			'return { lute = { check = { definitions = { large = "./large.d.luau" } } } }'
		)
		fs.writeStringToFile(path.join(workdir, "valid.luau"), "local x: number = large.p11000.value")
		fs.writeStringToFile(path.join(workdir, "invalid.luau"), "local x: string = large.p11000.value")

		local valid = process.run({ lutePath, "check", "valid.luau" }, { cwd = path.format(workdir) })
		local invalid = process.run({ lutePath, "check", "invalid.luau" }, { cwd = path.format(workdir) })
		fs.removeDirectory(workdir, { recursive = true })

		assert.eq(valid.exitcode, 0)
		assert.eq(invalid.exitcode, 1)
		assert.strContains(invalid.stdout, "TypeError")
	end)
end)

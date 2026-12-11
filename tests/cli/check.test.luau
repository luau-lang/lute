local path = require("@std/path")
local process = require("@std/process")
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

	suite:case("appliesFflagsOption", function(assert)
		local testFilePath = path.format(path.join("tests", "src", "staticrequires", "fflags.luau"))

		local result = process.run({ lutePath, "check", testFilePath })
		assert.eq(result.exitcode, 0)

		result = process.run({ lutePath, "check", "--fflags=LuauSolverConstraintLimit=1", testFilePath })
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "Code is too complex to typecheck")
	end)

	suite:case("warnsOnInvalidFflags", function(assert)
		local testFilePath = path.format(path.join("tests", "src", "staticrequires", "fflags.luau"))

		local result = process.run({
			lutePath,
			"check",
			"--fflags=LuteNotARealFlag,LuauSolverConstraintLimit=many",
			testFilePath,
		})
		assert.eq(result.exitcode, 0)
		assert.strContains(result.stderr, "unrecognized flag 'LuteNotARealFlag'")
		assert.strContains(result.stderr, "flag 'LuauSolverConstraintLimit' expects an integer, got 'many'")
	end)
end)

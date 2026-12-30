local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
const system = require("@std/system")
local test = require("@std/test")

local lutePath = path.format(process.execPath())

const TYPE_ERROR = "local x: number = 'not a number'\nreturn x\n"
const workdir = path.join(system.tmpdir(), "lute_check_ignores_test")

const function writeFile(contents: string, ...: string)
	const target = path.join(workdir, ...)
	fs.createDirectory(path.dirname(target), { makeParents = true })
	fs.writeStringToFile(target, contents)
end

const function checkFrom(cwd: path.Path, ...: string): process.ProcessResult
	return process.run({ lutePath, "check", ... }, { cwd = path.format(cwd) })
end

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
end)

test.suite("LuteCheckIgnores", function(suite)
	suite:beforeEach(function()
		if fs.exists(workdir) then
			fs.removeDirectory(workdir, { recursive = true })
		end
		fs.createDirectory(workdir)
	end)

	suite:afterEach(function()
		fs.removeDirectory(workdir, { recursive = true })
	end)

	suite:case("skipsIgnoredFilesInADirectory", function(assert)
		writeFile([[return { lute = { check = { ignores = { "**/*.d.luau", "vendor/**" } } } }]], ".config.luau")
		writeFile(TYPE_ERROR, "src", "types.d.luau")
		writeFile(TYPE_ERROR, "src", "main.luau")
		writeFile(TYPE_ERROR, "vendor", "dep.luau")

		const result = checkFrom(workdir, ".")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "main.luau:1:")
		assert.strNotContains(result.stdout, "types.d.luau")
		assert.strNotContains(result.stdout, "dep.luau")
	end)

	suite:case("skipsIgnoredFilesPassedByName", function(assert)
		writeFile([[return { lute = { check = { ignores = { "**/ignored.luau" } } } }]], ".config.luau")
		writeFile(TYPE_ERROR, "ignored.luau")
		writeFile("return 1\n", "included.luau")

		const allIgnored = checkFrom(workdir, "ignored.luau")
		assert.eq(allIgnored.exitcode, 0)
		assert.eq(allIgnored.stdout, "")

		const absolute = checkFrom(workdir, path.format(path.join(workdir, "ignored.luau")), "included.luau")
		assert.eq(absolute.exitcode, 0)
		assert.eq(absolute.stdout, "")
	end)

	suite:case("matchesIgnoresRelativeToTheConfig", function(assert)
		writeFile([[return { lute = { check = { ignores = { "project/generated/**" } } } }]], ".config.luau")
		writeFile(TYPE_ERROR, "project", "generated", "api.luau")
		writeFile(TYPE_ERROR, "project", "main.luau")

		const result = checkFrom(path.join(workdir, "project"), ".")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "main.luau:1:")
		assert.strNotContains(result.stdout, "api.luau")
	end)

	suite:case("checksIgnoredFilesRequiredByOtherFiles", function(assert)
		writeFile([[return { lute = { check = { ignores = { "**/ignored.luau" } } } }]], ".config.luau")
		writeFile(TYPE_ERROR, "ignored.luau")
		writeFile([[return require("./ignored")]], "main.luau")

		const result = checkFrom(workdir, "main.luau", "ignored.luau")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "ignored.luau:1:")
	end)

	suite:case("errorsWhenIgnoresIsNotAnArrayOfGlobs", function(assert)
		writeFile([[return { lute = { check = { ignores = "**/ignored.luau" } } }]], ".config.luau")
		writeFile("return 1\n", "main.luau")

		const result = checkFrom(workdir, "main.luau")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "lute.check.ignores must be an array of filepaths")
	end)
end)

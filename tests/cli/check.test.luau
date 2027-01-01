local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local test = require("@std/test")

local lutePath = path.format(process.execPath())
local tmpDir = path.join(system.tmpdir(), `lute-check-{process.pid()}`)

local function firstLineLength(source: string, line: number): number
	local current = 1
	for text in string.gmatch(source .. "\n", "([^\n]*)\n") do
		if current == line then
			return #text
		end
		current += 1
	end
	error(`source has no line {line}`)
end

local function diagnosticLines(output: string): { string }
	local lines = {}
	for line in string.gmatch(output, "[^\r\n]+") do
		if string.find(line, ": (W0) ", 1, true) then
			table.insert(lines, line)
		end
	end
	return lines
end

test.suite("LuteTypeCheck", function(suite)
	suite:beforeEach(function()
		if fs.exists(tmpDir) then
			fs.removeDirectory(tmpDir, { recursive = true })
		end
		fs.createDirectory(tmpDir)
	end)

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

	suite:case("multiLineDiagnosticEndsAtFirstLine", function(assert)
		-- Repro from https://github.com/luau-lang/lute/issues/1317
		local source = table.concat({
			"--stylua: ignore",
			"type Repro = rawget<",
			">",
			"type Repro = rawget<",
			"    --",
			"    --",
			">",
			"local a: true = {",
			"\t--",
			"}",
			"",
		}, "\n")
		local testFilePath = path.join(tmpDir, "repro.luau")
		fs.writeStringToFile(testFilePath, source)

		local result = process.run({ lutePath, "check", path.format(testFilePath) })
		assert.eq(result.exitcode, 1)

		local lines = diagnosticLines(result.stdout)
		assert.eq(#lines, 3)

		for _, line in lines do
			local beginLine, endColumn = string.match(line, ":(%d+):%d+%-(%d+):")
			assert.neq(beginLine, nil)
			assert.neq(endColumn, nil)
			assert.eq(tonumber(endColumn), firstLineLength(source, tonumber(beginLine) :: number))
		end
	end)

	suite:case("singleLineDiagnosticColumnsUnchanged", function(assert)
		local source = table.concat({
			"type Repro = rawget<>",
			"type Repro2 = rawget<>",
			"local a: true = {}",
			"",
		}, "\n")
		local testFilePath = path.join(tmpDir, "repro.luau")
		fs.writeStringToFile(testFilePath, source)

		local result = process.run({ lutePath, "check", path.format(testFilePath) })
		assert.eq(result.exitcode, 1)

		local filePath = path.format(testFilePath)
		assert.strContains(result.stdout, `{filePath}:1:14-21:`)
		assert.strContains(result.stdout, `{filePath}:2:15-22:`)
		assert.strContains(result.stdout, `{filePath}:3:17-18:`)
	end)
end)

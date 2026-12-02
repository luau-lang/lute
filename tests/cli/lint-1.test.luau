local fs = require("@std/fs")
local path = require("@std/path")
local tableext = require("@std/tableext")
local test = require("@std/test")
local lintFixture = require("./lint/fixture")

local lutePath = lintFixture.lutePath
local defaultRulesPaths = lintFixture.defaultRulesPaths
local LINT_RULE_MESSAGES = lintFixture.LINT_RULE_MESSAGES
local USAGE = lintFixture.USAGE
local alwaysErrorsRule = lintFixture.alwaysErrorsRule
local LUAURC_CONTENT = lintFixture.LUAURC_CONTENT
local executionModeArgs = lintFixture.executionModeArgs

test.suite("lute lint", function(suite)
	local fixture = lintFixture.new("lint-1", suite)
	local tmpDir = fixture.tmpDir
	local rulesDir = fixture.rulesDir
	local runProcess = fixture.runProcess
	local lintTestHelper = fixture.lintTestHelper

	suite:case("luteLintHelpMessage", function(assert)
		local result = runProcess({ lutePath, "lint", "-h" })

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, USAGE)

		result = runProcess({ lutePath, "lint", "--h" })

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, USAGE)

		result = runProcess({ lutePath, "lint", "--help" })

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, USAGE)
	end)

	suite:case("luteLintErrorCode0WithNoViolations", function(assert)
		local output = lintTestHelper(assert, { content = "", expectedExitCode = 0 })

		assert.eq(output, "")
	end)

	suite:case("luteLintVerbose", function(assert)
		local output = lintTestHelper(assert, {
			content = "",
			expectedExitCode = 0,
			extraOptions = { "-v" },
			outputExpectations = {
				{ expectedOutput = "Applying lint rules", count = 1 },
				{ expectedOutput = "Printing violations from 0 files", count = 1 },
			},
		})

		assert.neq(output:find("Reading input file '.+violator%.luau'"), nil)
		assert.neq(output:find("Parsing input file '.+violator%.luau'"), nil)
	end)

	suite:case("divideByZero", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1 / 0
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:11-16 ──
   │
 1 │ local x = 1 / 0
   │           ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	-- Fixes on one line are applied last-to-first so the columns of the earlier ones stay valid
	suite:case("autofixes many fixes on one line", function(assert)
		lintTestHelper(assert, {
			content = "local _t = {1 / 0, 2 / 0, 3 / 0, 4 / 0, 5 / 0, 6 / 0, 7 / 0, 8 / 0, 9 / 0, 10 / 0, 11 / 0, 12 / 0, 13 / 0, 14 / 0, 15 / 0, 16 / 0, 17 / 0, 18 / 0, 19 / 0, 20 / 0, 21 / 0, 22 / 0, 23 / 0, 24 / 0}\n",
			expectedExitCode = 0,
			expectedAutofixContents = "local _t = {math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge, math.huge}\n",
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
		})
	end)

	suite:case("autofixes two shortening fixes on each of several lines", function(assert)
		lintTestHelper(assert, {
			content = [[
local compact = true
local v1 = if compact then UDim2.new(0, 1, 0, 1) else UDim2.new(0, 11, 0, 21)
local v2 = if compact then UDim2.new(0, 2, 0, 2) else UDim2.new(0, 12, 0, 22)
return { v1, v2 }
]],
			expectedExitCode = 0,
			expectedAutofixContents = [[
local compact = true
local v1 = if compact then UDim2.fromOffset(1, 1) else UDim2.fromOffset(11, 21)
local v2 = if compact then UDim2.fromOffset(2, 2) else UDim2.fromOffset(12, 22)
return { v1, v2 }
]],
			customRuleContents = [[
local query = require("@std/syntax/query")
local utils = require("@std/syntax/utils")

local function isZero(expr)
	return expr.tag == "number" and expr.value == 0
end

return table.freeze({
	name = "prefer_from_offset",
	lint = function(cst, sourcepath)
		return query
			.findAllFromRoot(cst, utils.isExprCall)
			:filter(function(call)
				local func, args = call.func, call.arguments
				return func.tag == "indexname"
					and func.expression.tag == "global"
					and func.expression.name.text == "UDim2"
					and func.index.text == "new"
					and #args == 4
					and isZero(args[1])
					and isZero(args[3])
			end)
			:mapToArray(function(call)
				return {
					lintname = "prefer_from_offset",
					location = call.location,
					message = "Use UDim2.fromOffset for an offset-only UDim2.",
					severity = "warning",
					sourcepath = sourcepath,
					suggestedfix = { fix = `UDim2.fromOffset({call.arguments[2].value}, {call.arguments[4].value})` },
				}
			end)
	end,
})
]],
			disableDefaultLints = true,
		})
	end)

	suite:case("divideByZeroAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
local _x = 1 / 0
local _y = -3 // 0
local _z = 4 % 0
local _nan = 0 / 0
local _negnan = -0 / 0
]],
			expectedExitCode = 0,
			expectedAutofixContents = [[
local _x = math.huge
local _y = -math.huge
local _z = math.nan
local _nan = math.nan
local _negnan = math.nan
]],
		})
	end)

	suite:case("almostSwapped", function(assert)
		lintTestHelper(assert, {
			content = [[
a = b
b = a

local x = 0
local y = "hello"
x = y
y = x

local t = { a = 1, b = 2 }
t.a = t.b
t.b = t.a

if true then
	t["a"] = t["b"]
	t["b"] = t["a"]
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.almost_swapped,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 4 },
				{
					expectedOutput = [[
violator.luau:1:1-2:6 ──
   │
 1 │ ╭ a = b
 2 │ │ b = a
   │ ╰─────^
   │

Suggested fix: a, b = b, a
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:6:1-7:6 ──
   │
 6 │ ╭ x = y
 7 │ │ y = x
   │ ╰─────^
   │

Suggested fix: x, y = y, x
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:10:1-11:10 ──
    │
 10 │ ╭ t.a = t.b
 11 │ │ t.b = t.a
    │ ╰─────────^
    │

Suggested fix: t.a, t.b = t.b, t.a
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:14:2-15:17 ──
    │
 14 │ ╭     t["a"] = t["b"]
 15 │ │     t["b"] = t["a"]
    │ ╰───────────────────^
    │

Suggested fix: t["a"], t["b"] = t["b"], t["a"]
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("almostSwappedAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
a = b
b = a

local x = 0
local y = "hello"
x = y
y = x

local t = { a = 1, b = 2 }
t.a = t.b
t.b = t.a

if true then
	t["a"] = t["b"]
	t["b"] = t["a"]
end
]],
			expectedExitCode = 0,
			expectedAutofixContents = [[
a, b = b, a

local x = 0
local y = "hello"
x, y = y, x

local t = { a = 1, b = 2 }
t.a, t.b = t.b, t.a

if true then
	t["a"], t["b"] = t["b"], t["a"]
end
]],
		})
	end)

	suite:case("luteLintCustomRulesDir", function(assert)
		-- Setup
		fs.createDirectory(rulesDir)
		fs.writeStringToFile(path.join(rulesDir, ".luaurc"), LUAURC_CONTENT)
		-- Copy almostSwapped.luau to rulesDir/almostSwapped.luau
		fs.copy(defaultRulesPaths.almost_swapped, path.join(rulesDir, "almost_swapped.luau"))
		-- Copy divide_by_zero to rulesDir/divide_by_zero/init.luau
		local divideByZeroDir = path.join(rulesDir, "divide_by_zero")
		fs.createDirectory(divideByZeroDir)
		fs.copy(defaultRulesPaths.divide_by_zero, path.join(divideByZeroDir, "init.luau"))
		fs.writeStringToFile(
			path.join(rulesDir, "bogus.txt"),
			[[
not a luau file
]]
		)

		lintTestHelper(assert, {
			content = [[
local x = 1 / 0

a = b
b = a
]],
			expectedExitCode = 1,
			rulePath = rulesDir,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:11-16 ──
   │
 1 │ local x = 1 / 0
   │           ^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:3:1-4:6 ──
   │
 3 │ ╭ a = b
 4 │ │ b = a
   │ ╰─────^
   │
]],
					count = 1,
				},
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 1 },
			},
		})

		fs.removeDirectory(rulesDir, { recursive = true })
	end)

	suite:case("luteLintMultipleRulesButOneErrors", function(assert)
		-- Setup
		fs.createDirectory(rulesDir)
		fs.writeStringToFile(path.join(rulesDir, ".luaurc"), LUAURC_CONTENT)
		-- Copy almostSwapped.luau to rulesDir/almostSwapped.luau
		fs.copy(defaultRulesPaths.almost_swapped, path.join(rulesDir, "almost_swapped.luau"))
		-- Create a rule that fails
		fs.writeStringToFile(path.join(rulesDir, "erroring_rule.luau"), alwaysErrorsRule)

		local output = lintTestHelper(assert, {
			content = [[a = b
b = a
]],
			expectedExitCode = 2,
			rulePath = rulesDir,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 1 },
				{
					expectedOutput = [[violator.luau:1:1-2:6 ──
   │
 1 │ ╭ a = b
 2 │ │ b = a
   │ ╰─────^
   │
]],
					count = 1,
				},
			},
		})

		assert.neq(
			output:find(
				"Error applying lint rule 'AlwaysErrors': .+[/\\]lints[/\\]erroring_rule%.luau:4: This rule always errors",
				1
			),
			nil
		)

		-- Teardown
		fs.removeDirectory(rulesDir, { recursive = true })
	end)

	suite:case("luteLintViolationInFileWithoutStatements", function(assert)
		local wholeFileRule = [[
return table.freeze({
	name = "whole_file",
	lint = function(cst, sourcepath)
		return {
			{
				lintname = "whole_file",
				location = cst.location,
				message = "Reported for the whole file.",
				severity = "warning",
				sourcepath = sourcepath,
			},
		}
	end,
})
]]

		for _, content in { "", "-- only a comment\n" } do
			lintTestHelper(assert, {
				content = content,
				expectedExitCode = 1,
				customRuleContents = wholeFileRule,
				disableDefaultLints = true,
				outputExpectations = {
					{ expectedOutput = "warning[whole_file]: Reported for the whole file.", count = 1 },
					{ expectedOutput = "Error linting file", count = 0 },
				},
			})
		end
	end)

	suite:case("luteLintRuleErrorExitsWith2", function(assert)
		lintTestHelper(assert, {
			content = "local _x = 1\n",
			expectedExitCode = 2,
			customRuleContents = alwaysErrorsRule,
			disableDefaultLints = true,
			outputExpectations = { { expectedOutput = "Error applying lint rule 'AlwaysErrors'", count = 1 } },
		})
	end)

	suite:case("luteLintRuleErrorWithJsonExitsWith2", function(assert)
		lintTestHelper(assert, {
			content = "local _x = 1\n",
			expectedExitCode = 2,
			customRuleContents = alwaysErrorsRule,
			disableDefaultLints = true,
			extraOptions = { "--json" },
			outputExpectations = { { expectedOutput = "Error applying lint rule 'AlwaysErrors'", count = 1 } },
		})
	end)

	suite:case("luteLintInvalidRuleExitsWith2", function(assert)
		lintTestHelper(assert, {
			content = "local _x = 1\n",
			expectedExitCode = 2,
			customRuleContents = [[
return table.freeze({
	name = "NoLintFunction",
})
]],
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = "custom_rule.luau: must return a table with a 'lint' function property",
					count = 1,
				},
			},
		})
	end)

	suite:case("luteLintFileThatFailsToParseExitsWith2", function(assert)
		local lintee = path.format(path.join(tmpDir, "lintee.luau"))
		fs.writeStringToFile(lintee, "bogus")

		for _, args in executionModeArgs do
			local lintArgs = { lutePath, "lint", lintee }
			tableext.extend(lintArgs, args)
			local result = runProcess(lintArgs)

			assert.eq(result.exitcode, 2)
			assert.strContains(result.stdout, "Error linting file")
		end

		fs.remove(lintee)
	end)

	suite:case("luteLintMultipleInputFiles", function(assert)
		-- Setup
		-- Create multiple files that violate the rule
		local violatorPath1 = path.format(path.join(tmpDir, "violator1.luau"))
		fs.writeStringToFile(
			violatorPath1,
			[[
local x = 1 / 0

a = b
b = a
    ]]
		)

		local modulePath = path.join(tmpDir, "module")
		fs.createDirectory(modulePath)
		local violatorPath2 = path.format(path.join(modulePath, "violator2.lua"))
		fs.writeStringToFile(
			violatorPath2,
			[[
local y = 10 / 0

local x = 0
local y = "hello"
x = y
y = x
    ]]
		)
		fs.writeStringToFile(path.format(path.join(modulePath, "not_luau.txt")), "blablabla")

		-- Do
		-- Run the transformer on the transformee
		local result = runProcess({ lutePath, "lint", "-v", violatorPath1, path.format(modulePath) })

		-- Check
		assert.eq(result.exitcode, 1)

		assert.eq(#result.stdout:split(LINT_RULE_MESSAGES.divide_by_zero), 3)
		local expected = [[
violator1.luau:1:11-16 ──
   │
 1 │ local x = 1 / 0
   │           ^^^^^
   │
]]
		assert.strContains(result.stdout, expected)

		expected = [[
violator2.lua:1:11-17 ──
   │
 1 │ local y = 10 / 0
   │           ^^^^^^
   │
]]
		assert.strContains(result.stdout, expected)

		assert.eq(#result.stdout:split(LINT_RULE_MESSAGES.almost_swapped), 3)
		expected = [[
violator1.luau:3:1-4:6 ──
   │
 3 │ ╭ a = b
 4 │ │ b = a
   │ ╰─────^
   │
]]
		assert.strContains(result.stdout, expected)

		expected = [[
violator2.lua:5:1-6:6 ──
   │
 5 │ ╭ x = y
 6 │ │ y = x
   │ ╰─────^
   │
]]
		assert.strContains(result.stdout, expected)
		expected = "Skipping non%-Luau file '.+[/\\]module[/\\]not_luau%.txt'"
		assert.neq(result.stdout:find(expected, 1, false), nil)

		-- Teardown
		fs.remove(violatorPath1)
		fs.removeDirectory(modulePath, { recursive = true })
	end)

	suite:case("luteLintMultipleFilesWithErrorsRecovers", function(assert)
		-- Setup
		-- Create multiple files that violate the rule
		local lintee = path.format(path.join(tmpDir, "lintee.luau"))
		fs.writeStringToFile(lintee, "bogus")

		local violatorPath = path.format(path.join(tmpDir, "violator1.luau"))
		fs.writeStringToFile(
			violatorPath,
			[[
local x = 1 / 0

a = b
b = a
    ]]
		)

		-- Do
		-- Run the transformer on the transformee
		local result = runProcess({ lutePath, "lint", lintee, violatorPath })

		-- Check
		assert.eq(result.exitcode, 2)

		local expected = [[
lintee.luau': @std/syntax/parser.luau:22: parsing failed:
(0, 0) - (0, 5): Incomplete statement: expected assignment or a function call
]]
		assert.strContains(result.stdout, expected)

		assert.strContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
		assert.strContains(result.stdout, LINT_RULE_MESSAGES.almost_swapped)

		-- Teardown
		fs.remove(lintee)
		fs.remove(violatorPath)
	end)

	suite:case("luteLintDefaultRules", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1 / 0

a = b
b = a
]],
			expectedExitCode = 1,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:11-16 ──
   │
 1 │ local x = 1 / 0
   │           ^^^^^
   │
]],
					count = 1,
				},
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 1 },
				{
					expectedOutput = [[
violator.luau:3:1-4:6 ──
   │
 3 │ ╭ a = b
 4 │ │ b = a
   │ ╰─────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("luteLintWarningSuppression", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-ignore(divide_by_zero)
local x = 1 / 0

-- lute-lint-ignore(divide_by_zero)
if true then
	local y = 10 / 0
end

a = b
b = a
]],
			expectedExitCode = 1,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 0 },
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 1 },
				{
					expectedOutput = [[
violator.luau:9:1-10:6 ──
    │
 9  │ ╭ a = b
 10 │ │ b = a
    │ ╰─────^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionIsLimitedToFollowingStatement", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-ignore(divide_by_zero)
local x = 1 / 0

if true then
	local y = 10 / 0
end

local z = 1 / 0
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 2 },
				{
					expectedOutput = [[
violator.luau:5:12-18 ──
   │
 5 │     local y = 10 / 0
   │               ^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:8:11-16 ──
   │
 8 │ local z = 1 / 0
   │           ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionIsLimitedToFollowingStatement2", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1 / 0

-- lute-lint-ignore(divide_by_zero)
if true then
	local y = 10 / 0
end

local z = 1 / 0
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 2 },
				{
					expectedOutput = [[
violator.luau:1:11-16 ──
   │
 1 │ local x = 1 / 0
   │           ^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:8:11-16 ──
   │
 8 │ local z = 1 / 0
   │           ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionIsLimitedToFollowingStatement3", function(assert)
		lintTestHelper(assert, {
			content = [[
local function foo()
	-- lute-lint-ignore(divide_by_zero)
	local y = 3 / 0

	return 3 / 0
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:5:9-14 ──
   │
 5 │     return 3 / 0
   │            ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionIsLimitedToFollowingStatement4", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	-- lute-lint-ignore(divide_by_zero)
	local y = 3 / 0

	return 3 / 0
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:5:9-14 ──
   │
 5 │     return 3 / 0
   │            ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionIsLimitedToFollowingStatement5", function(assert)
		lintTestHelper(assert, {
			content = [[
while true do
	-- lute-lint-ignore(divide_by_zero)
	local y = 3 / 0

	return 3 / 0
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:5:9-14 ──
   │
 5 │     return 3 / 0
   │            ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionIsLimitedToFollowingStatement6", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = {}
for _, _ in t do
	-- lute-lint-ignore(divide_by_zero)
	local y = 3 / 0

	return 3 / 0
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:6:9-14 ──
   │
 6 │     return 3 / 0
   │            ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionForMultiNodeViolation", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-ignore(almost_swapped)
a = b
b = a
    ]],
			expectedExitCode = 0,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 0 },
			},
		})
	end)

	suite:case("suppressionForMultiNodeViolationPartial", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-ignore(almost_swapped)
a = b
b = a
a = b
    ]],
			expectedExitCode = 1,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 1 },
				{
					expectedOutput = [[
violator.luau:3:1-4:6 ──
   │
 3 │ ╭ b = a
 4 │ │ a = b
   │ ╰─────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("suppressionOfOneStatementAmongMany", function(assert)
		local lines = {}
		local reported: { { expectedOutput: string, count: number? } } = {}
		for index = 1, 60 do
			if index == 30 then
				table.insert(lines, "-- lute-lint-ignore(divide_by_zero)")
			end
			if index == 10 or index == 30 or index == 31 or index == 50 then
				table.insert(lines, "print(n / 0)")
				if index ~= 30 then
					table.insert(reported, { expectedOutput = `violator.luau:{#lines}:7-12 ──`, count = 1 })
				end
			else
				table.insert(lines, "print(n)")
			end
		end
		table.insert(reported, { expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 3 })

		lintTestHelper(assert, {
			content = table.concat(lines, "\n") .. "\n",
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = reported,
		})
	end)

	suite:case("suppressionForMultiNodeViolationAmongMany", function(assert)
		local lines = {}
		local reportedLine = 0
		for index = 1, 60 do
			if index == 20 then
				table.insert(lines, "-- lute-lint-ignore(almost_swapped)")
			end
			if index == 20 or index == 40 then
				table.insert(lines, "a = b")
				if index == 40 then
					reportedLine = #lines
				end
				table.insert(lines, "b = a")
			else
				table.insert(lines, "print(n)")
			end
		end

		lintTestHelper(assert, {
			content = table.concat(lines, "\n") .. "\n",
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.almost_swapped,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 1 },
				{ expectedOutput = `violator.luau:{reportedLine}:1-{reportedLine + 1}:6 ──`, count = 1 },
			},
		})
	end)
end)

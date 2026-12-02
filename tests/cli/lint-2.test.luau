local fs = require("@std/fs")
local path = require("@std/path")
local test = require("@std/test")
local lintFixture = require("./lint/fixture")

local lutePath = lintFixture.lutePath
local defaultRulesPaths = lintFixture.defaultRulesPaths
local LINT_RULE_MESSAGES = lintFixture.LINT_RULE_MESSAGES

test.suite("lute lint", function(suite)
	local fixture = lintFixture.new("lint-2", suite)
	local tmpDir = fixture.tmpDir
	local runProcess = fixture.runProcess
	local lintTestHelper = fixture.lintTestHelper

	suite:case("suppressionInsideAFunctionAmongMany", function(assert)
		local lines = {}
		for _ = 1, 30 do
			table.insert(lines, "print(n)")
		end
		table.insert(lines, "local function _f()")
		local reportedLine = 0
		for index = 1, 40 do
			if index == 20 then
				table.insert(lines, "\t-- lute-lint-ignore(divide_by_zero)")
				table.insert(lines, "\tprint(n / 0)")
			elseif index == 21 then
				table.insert(lines, "\tprint(n / 0)")
				reportedLine = #lines
			else
				table.insert(lines, "\tprint(n)")
			end
		end
		table.insert(lines, "end")

		lintTestHelper(assert, {
			content = table.concat(lines, "\n") .. "\n",
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{ expectedOutput = `violator.luau:{reportedLine}:8-13 ──`, count = 1 },
			},
		})
	end)

	suite:case("nestedSuppressions", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-ignore(divide_by_zero)
local function _foo()
    local _x = 1/0
    local function _bar()
        -- lute-lint-ignore(almost_swapped)
        a = b
		b = a
    end
end
    ]],
			expectedExitCode = 0,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 0 },
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 0 },
			},
		})
	end)

	suite:case("jsonOutput", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1 / 0
    ]],
			expectedExitCode = 0,
			extraOptions = { "-j" },
			outputExpectations = {
				{
					expectedOutput = [[
{
    "items": [
        {
            "items": [
                {
                    "message": "This variable is unused. Prefix its name with '_' to indicate that it is intentionally unused.",
                    "codeDescription": "https://lute.luau.org/cli/lint/unused_variable.html",
                    "source": "lute lint",
                    "code": "unused_variable",
                    "severity": 2,
                    "tags": [
                        1
                    ],
                    "range": {
                        "start": {
                            "character": 6,
                            "line": 0
                        },
                        "end": {
                            "character": 7,
                            "line": 0
                        }
                    }
                },
                {
                    "message": "Dividing by zero will always result in NaN, consider using `math.nan` instead.",
                    "codeDescription": "https://lute.luau.org/cli/lint/divide_by_zero.html",
                    "source": "lute lint",
                    "code": "divide_by_zero",
                    "severity": 2,
                    "range": {
                        "start": {
                            "character": 10,
                            "line": 0
                        },
                        "end": {
                            "character": 15,
                            "line": 0
                        }
                    },
                    "suggestedfix": {
                        "range": {
                            "start": {
                                "character": 10,
                                "line": 0
                            },
                            "end": {
                                "character": 15,
                                "line": 0
                            }
                        },
                        "fix": "math.huge"
                    }
                }
            ],
            "uri":]], -- URI has absolute tmpdir path, so we cut off here
					count = 1,
				},
			},
		})
	end)

	suite:case("luteLintRespectsGitignore", function(assert)
		-- Setup
		-- Create a module directory with a .gitignore that ignores one file
		local modulePath = path.join(tmpDir, "module")
		fs.createDirectory(modulePath)
		local violatorPath1 = path.format(path.join(modulePath, "violator1.luau"))
		fs.writeStringToFile(
			violatorPath1,
			[[
local x = 10 / 0
    ]]
		)
		local violatorPath2 = path.format(path.join(modulePath, "violator2.luau"))
		fs.writeStringToFile(
			violatorPath2,
			[[
local y = 10 / 0
    ]]
		)
		fs.writeStringToFile(path.format(path.join(modulePath, ".gitignore")), "violator2.luau\n")

		-- Do
		-- Run the transformer on the transformee
		local result = runProcess({ lutePath, "lint", path.format(modulePath) })

		-- Check
		assert.eq(result.exitcode, 1)

		assert.strContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero, 1)
		local expected = [[
violator1.luau:1:11-17 ──
   │
 1 │ local x = 10 / 0
   │           ^^^^^^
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
		assert.strNotContains(result.stdout, expected)

		-- Teardown
		fs.removeDirectory(modulePath, { recursive = true })
	end)

	suite:case("luteLintReportDirective", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1 / 0
-- lute-lint-ignore(divide_by_zero)
if true then
	local z = 3 / 0
	-- lute-lint-report(divide_by_zero)
	local y = 10 / 0
end
    ]],
			expectedExitCode = 1,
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
violator.luau:6:12-18 ──
   │
 6 │     local y = 10 / 0
   │               ^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("luteLintReportDirectiveInsideIgnoredStatements", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-ignore(divide_by_zero)
local f = function()
	-- lute-lint-report(divide_by_zero)
	print(1 / 0)
end

-- lute-lint-ignore(divide_by_zero)
for _ = 1, 2 do
	-- lute-lint-report(divide_by_zero)
	print(2 / 0)
end

-- lute-lint-ignore(divide_by_zero)
function g()
	-- lute-lint-report(divide_by_zero)
	print(3 / 0)
end

-- lute-lint-ignore(divide_by_zero)
do
	-- lute-lint-report(divide_by_zero)
	print(4 / 0)
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 4 },
				{ expectedOutput = "violator.luau:4:8-13", count = 1 },
				{ expectedOutput = "violator.luau:10:8-13", count = 1 },
				{ expectedOutput = "violator.luau:16:8-13", count = 1 },
				{ expectedOutput = "violator.luau:22:8-13", count = 1 },
			},
		})
	end)

	suite:case("luteLintGlobalIgnoreDirective", function(assert)
		lintTestHelper(assert, {
			content = [[
-- lute-lint-global-ignore(divide_by_zero)
local x = 1 / 0
-- lute-lint-report(divide_by_zero)
if true then
	local z = 3 / 0
	-- lute-lint-ignore(divide_by_zero)
	local y = 10 / 0
end
    ]],
			expectedExitCode = 1,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = [[
violator.luau:5:12-17 ──
   │
 5 │     local z = 3 / 0
   │               ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("luteLintUnsuppressibleRuleIgnoresDirectives", function(assert)
		local configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["divide_by_zero"] = {
					suppressible = false
				}
			}
		}
	}
}
]]

		lintTestHelper(assert, {
			content = [[
-- lute-lint-global-ignore(divide_by_zero)
-- lute-lint-global-ignore(almost_swapped)
local x = 1 / 0
-- lute-lint-ignore(divide_by_zero)
if true then
	local y = 10 / 0
	-- lute-lint-report(divide_by_zero)
	local z = 3 / 0
end
a = b
b = a
    ]],
			expectedExitCode = 1,
			configContents = configContents,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 3 },
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 0 },
			},
		})
	end)

	suite:case("luteLintStringInput", function(assert)
		local inputString = [[
a = b
b = a
]]

		-- Do
		-- Run the linter on string input
		local result = runProcess({ lutePath, "lint", "-s", inputString })

		-- Check
		assert.eq(result.exitcode, 1)

		assert.strContains(result.stdout, LINT_RULE_MESSAGES.almost_swapped)
		local expected = [[
   ┌── input:1:1-2:6 ──
   │
 1 │ ╭ a = b
 2 │ │ b = a
   │ ╰─────^
   │
]]
		assert.strContains(result.stdout, expected)
	end)

	suite:case("luteLintStringInputVerbose", function(assert)
		local inputString = "local x = 1 / 0"

		-- Do
		-- Run the linter on string input with verbose flag
		local result = runProcess({ lutePath, "lint", "-v", "-s", inputString })

		-- Check
		assert.eq(result.exitcode, 1)

		assert.strContains(result.stdout, "Parsing input string")
		assert.strContains(result.stdout, "Parsing global lint ignores in input string")
		assert.strContains(result.stdout, "Applying lint rules")
		assert.strContains(result.stdout, "Printing violations from string input")
		assert.strContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
	end)

	suite:case("luteLintStringInputWithNoViolations", function(assert)
		local inputString = "x = 1 + 2"

		-- Do
		-- Run the linter on string input
		local result = runProcess({ lutePath, "lint", "-v", "-s", inputString })

		-- Check
		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "No lint violations found.")
	end)

	suite:case("luteLintStringInputJsonOutput", function(assert)
		local inputString = "local x = 1 / 0"

		-- Do
		-- Run the linter on string input with json flag
		local result = runProcess({ lutePath, "lint", "-j", "-s", inputString })

		-- Check
		assert.eq(result.exitcode, 0)

		local expected = [=[
[
    {
        "message": "This variable is unused. Prefix its name with '_' to indicate that it is intentionally unused.",
        "codeDescription": "https://lute.luau.org/cli/lint/unused_variable.html",
        "source": "lute lint",
        "code": "unused_variable",
        "severity": 2,
        "tags": [
            1
        ],
        "range": {
            "start": {
                "character": 6,
                "line": 0
            },
            "end": {
                "character": 7,
                "line": 0
            }
        }
    },
    {
        "message": "Dividing by zero will always result in NaN, consider using `math.nan` instead.",
        "codeDescription": "https://lute.luau.org/cli/lint/divide_by_zero.html",
        "source": "lute lint",
        "code": "divide_by_zero",
        "severity": 2,
        "range": {
            "start": {
                "character": 10,
                "line": 0
            },
            "end": {
                "character": 15,
                "line": 0
            }
        },
        "suggestedfix": {
            "range": {
                "start": {
                    "character": 10,
                    "line": 0
                },
                "end": {
                    "character": 15,
                    "line": 0
                }
            },
            "fix": "math.huge"
        }
    }
]]=]
		assert.strContains(result.stdout, expected)
	end)

	suite:case("luteLintIgnoreTableItem", function(assert)
		lintTestHelper(assert, {
			content = [[
local y = {
    -- lute-lint-ignore(divide_by_zero)
    x = 3 / 0
}

local z = 5 / 0
]],
			expectedExitCode = 1,
			outputExpectations = {
				{ expectedOutput = "Error linting file", count = 0 },
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
			},
		})
	end)

	suite:case("parenthesizedConditions", function(assert)
		lintTestHelper(assert, {
			content = [[
if (3 > 0) then
	print("Hello, world!")
elseif (false) then
	print("This won't print.")
end

local x = if (2 < 1) then 10 elseif (true) then 3 else 20

while ("hello" == "world") do
	print("Nope.")
end

repeat
	print("Still nope.")
until (5 == 5)
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.parenthesized_conditions,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.parenthesized_conditions,
					count = 6,
				},
				{
					expectedOutput = [[
violator.luau:1:4-11 ──
   │
 1 │ if (3 > 0) then
   │    ^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:3:8-15 ──
   │
 3 │ elseif (false) then
   │        ^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = "violator.luau:7:14-21 ──",
					count = 1,
				},
				{
					expectedOutput = [[
   │
 7 │ local x = if (2 < 1) then 10 elseif (true) then 3 else 20
   │              ^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = "violator.luau:7:37-43 ──",
					count = 1,
				},
				{
					expectedOutput = [[
   │
 7 │ local x = if (2 < 1) then 10 elseif (true) then 3 else 20
   │                                     ^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:9:7-27 ──
   │
 9 │ while ("hello" == "world") do
   │       ^^^^^^^^^^^^^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:15:7-15 ──
    │
 15 │ until (5 == 5)
    │       ^^^^^^^^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("parenthesizedConditionsAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
if (3 > 0) then
	print("Hello, world!")
elseif (false) then
	print("This won't print.")
end

local x = if (2 < 1) then 10 elseif (true) then 3 else 20

while ("hello" == "world") do
	print("Nope.")
end

repeat
	print("Still nope.")
until (5 == 5)
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.parenthesized_conditions,
			disableDefaultLints = true,
			expectedAutofixContents = [[
if 3 > 0 then
	print("Hello, world!")
elseif false then
	print("This won't print.")
end

local x = if 2 < 1 then 10 elseif true then 3 else 20

while "hello" == "world" do
	print("Nope.")
end

repeat
	print("Still nope.")
until 5 == 5
]],
		})
	end)

	suite:case("reportViolationsRemainingAfterAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
a = b
b = a

local x = t == { x = 3 }
]],
			expectedExitCode = 1,
			expectedAutofixContents = [[
a, b = b, a

local x = t == { x = 3 }
]],
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.constant_table_comparison,
					count = 1,
				},
				{ expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 0 },
			},
		})
	end)

	suite:case("constantTableComparison", function(assert)
		lintTestHelper(assert, {
			content = [[
local a = { 1, 2, 3 } == t
local b = t == { 4, 5, 6 }
local c = { 1 } == t
local d = t == ({ 4 } :: { string })
local e = t ~= { 1, 2 }
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.constant_table_comparison,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.constant_table_comparison,
					count = 5,
				},
				{
					expectedOutput = [[
violator.luau:1:11-27 ──
   │
 1 │ local a = { 1, 2, 3 } == t
   │           ^^^^^^^^^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:2:11-27 ──
   │
 2 │ local b = t == { 4, 5, 6 }
   │           ^^^^^^^^^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:3:11-21 ──
   │
 3 │ local c = { 1 } == t
   │           ^^^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:4:11-37 ──
   │
 4 │ local d = t == ({ 4 } :: { string })
   │           ^^^^^^^^^^^^^^^^^^^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:5:11-24 ──
   │
 5 │ local e = t ~= { 1, 2 }
   │           ^^^^^^^^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("constantTableComparisonAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
local a = {} == t
local b = t == {}
local c = t == ({})
local d = t == ({} :: { string })
local e = t ~= {}
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.constant_table_comparison,
			disableDefaultLints = true,
			expectedAutofixContents = [[
local a = next(t) == nil
local b = next(t) == nil
local c = next(t) == nil
local d = next(t) == nil
local e = next(t) ~= nil
]],
		})
	end)

	suite:case("luteLintJsonOutputIncludesSuggestedfix", function(assert)
		local inputString = [[
			a = b
			b = a
		]]

		-- Do
		-- Run the linter on string input with json flag
		local result = runProcess({ lutePath, "lint", "-j", "-s", inputString })

		-- Check
		assert.eq(result.exitcode, 0)

		local expected = [=[
[
    {
        "message": "This looks like a failed attempt to swap.",
        "codeDescription": "https://lute.luau.org/cli/lint/almost_swapped.html",
        "source": "lute lint",
        "code": "almost_swapped",
        "severity": 2,
        "range": {
            "start": {
                "character": 3,
                "line": 0
            },
            "end": {
                "character": 8,
                "line": 1
            }
        },
        "suggestedfix": {
            "range": {
                "start": {
                    "character": 3,
                    "line": 0
                },
                "end": {
                    "character": 8,
                    "line": 1
                }
            },
            "fix": "a, b = b, a"
        }
    }
]]=]
		assert.strContains(result.stdout, expected)
	end)

	suite:case("noAny", function(assert)
		lintTestHelper(assert, {
			content = [[
local _x: any = 5
local _y: unknown = 5
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 1 },
			},
		})
	end)

	suite:case("noAnyFunctionParameter", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _f(_x: any, _y: unknown)
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 1 },
			},
		})
	end)

	suite:case("noAnyReturnType", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _f(): any
	return nil
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 1 },
			},
		})
	end)

	suite:case("noAnyTypeAlias", function(assert)
		lintTestHelper(assert, {
			content = [[
type _T = any
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 1 },
			},
		})
	end)

	suite:case("noAnyMultipleViolations", function(assert)
		lintTestHelper(assert, {
			content = [[
local _x: any = 5
local function _f(_y: any): any
	return nil
end
type _T = any
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 4 },
			},
		})
	end)

	suite:case("noAnyNoFalsePositiveOnPrefixed", function(assert)
		lintTestHelper(assert, {
			content = [[
type _T = module.any
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
		})
	end)

	suite:case("noAnyNoFalsePositiveOnUnknown", function(assert)
		lintTestHelper(assert, {
			content = [[
local _x: unknown = 5
local function _f(_y: unknown): unknown
	return nil
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
		})
	end)

	suite:case("noAnyInTableType", function(assert)
		lintTestHelper(assert, {
			content = [[
type _Property = { x: any }
type _Indexer = { [string]: any }
type _Quoted = { ["y"]: any }
type _Access = { read z: any }
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 4 },
				{ expectedOutput = "Error linting file", count = 0 },
			},
		})
	end)

	suite:case("noAnyInTableTypeIgnoreComment", function(assert)
		lintTestHelper(assert, {
			content = [[
type _T = {
	-- lute-lint-ignore(no_any)
	x: any,
	y: any,
}
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.no_any, count = 1 },
				{ expectedOutput = "Error linting file", count = 0 },
			},
		})
	end)

	suite:case("noAnyAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
local _x: any = 5
local function _f(_y: any): any
	return nil
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.no_any,
			disableDefaultLints = true,
			expectedAutofixContents = [[
local _x: unknown = 5
local function _f(_y: unknown): unknown
	return nil
end
]],
		})
	end)
end)

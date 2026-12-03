local fs = require("@std/fs")
local json = require("@std/json")
local path = require("@std/path")
local test = require("@std/test")
local lintFixture = require("./lint/fixture")

local lutePath = lintFixture.lutePath
local defaultRulesPaths = lintFixture.defaultRulesPaths
local LINT_RULE_MESSAGES = lintFixture.LINT_RULE_MESSAGES

test.suite("lute lint", function(suite)
	local fixture = lintFixture.new("lint-5", suite)
	local tmpDir = fixture.tmpDir
	local runProcess = fixture.runProcess
	local lintTestHelper = fixture.lintTestHelper

	suite:case("customRulesConfiguredWithOffDoNotRun", function(assert)
		local customRuleContents = [[
		return {
			name = "customRule",
			lint = function(cst, _sourcepath, _context)
				return {
					{
						lintname = "customRule",
						severity = "warning",
						message = "customRule",
						location = cst.location,
					}
				}
			end
		}
		]]

		local configContents = [[
		return {
			lute = {
				lint = {
					ruleconfigs = {
						["customRule"] = {
							off = true,
						}
					}
				}
			}
		}
		]]

		-- confirm violations with no config
		lintTestHelper(assert, {
			content = customRuleContents,
			expectedExitCode = 1,
			customRuleContents = customRuleContents,
			disableDefaultLints = true,
			outputExpectations = { { expectedOutput = "customRule" } },
		})

		-- confirm file doesn't violate with disabled rule config
		lintTestHelper(assert, {
			content = customRuleContents,
			expectedExitCode = 0,
			customRuleContents = customRuleContents,
			disableDefaultLints = true,
			configContents = configContents,
			outputExpectations = { { expectedOutput = "customRule", count = 0 } },
		})
	end)

	suite:case("configuredRuleSeverityOverridesDefault", function(assert)
		local configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["divide_by_zero"] = {
					severity = "error"
				}
			}
		}
	}
}
]]

		lintTestHelper(assert, {
			content = "local _ = 1 / 0",
			expectedExitCode = 1,
			configContents = configContents,
			outputExpectations = {
				{ expectedOutput = "error[divide_by_zero]", count = 1 },
				{ expectedOutput = "warning[divide_by_zero]", count = 0 },
			},
		})
	end)

	suite:case("rulesGivenByConfigRulepathsAreLoadedInAdditionToCliPassedRulesAndRan", function(assert)
		local ruleTemplate = [[
return {
	name = %q,
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = %q,
				severity = "warn",
				message = %q,
				location = cst.location
			}
		}
	end
}
		]]
		-- Create the config-provided rules (loaded via config.rulepaths, NOT via -r)
		local configuredAbsoluteRulePath = path.format(path.join(tmpDir, "configuredAbsRule.luau"))
		fs.writeStringToFile(
			configuredAbsoluteRulePath,
			(ruleTemplate :: any):format(
				"configuredAbsoluteRule",
				"configuredAbsoluteRule",
				"configuredAbsoluteRule ran."
			)
		)
		local configuredRelativePath = path.format(path.join(tmpDir, "configuredRelativeRule.luau"))
		fs.writeStringToFile(
			configuredRelativePath,
			(ruleTemplate :: any):format(
				"configuredRelativeRule",
				"configuredRelativeRule",
				"configuredRelativeRule ran."
			)
		)

		-- The CLI-provided rule is passed via customRuleContents (which uses -r),
		-- while the config-provided rules are referenced via config.rulepaths
		lintTestHelper(assert, {
			content = "local x = 1",
			expectedExitCode = 1,
			customRuleContents = [[
return {
	name = "cliRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "cliRule",
				severity = "warn",
				message = "CLI Rule Ran.",
				location = cst.location
			}
		}
	end
}
]],
			configContents = ([[
return {
	lute = {
		lint = {
			rulepaths = { %q, "./configuredRelativeRule.luau" },
		}
	}
}
]]):format(configuredAbsoluteRulePath),
			disableDefaultLints = true,
			outputExpectations = {
				-- both config-given and CLI-given rules should have ran
				{ expectedOutput = "configuredAbsoluteRule ran.", count = 1 },
				{ expectedOutput = "configuredRelativeRule ran.", count = 1 },
				{ expectedOutput = "CLI Rule Ran.", count = 1 },
			},
		})
	end)

	suite:case(
		"lute lint properly loads rule-specific configuration for rules provided by config.rulepaths",
		function(assert)
			local testSubDir = path.join(tmpDir, "module")
			fs.createDirectory(testSubDir)

			local configuredRulePath = path.join(testSubDir, "configuredRule.luau")
			local configuredRuleContents = [[
		return {
			name = "configuredRule",
			lint = function(cst, sourcepath, context)
				return {
					{
						lintname = "configuredRule",
						severity = "warn",
						message = `Configured Rule Ran with options.a = {context.options.a}`,
						location = cst.location,
						sourcepath = sourcepath,
					}
				}
			end
		}
		]]
			fs.writeStringToFile(configuredRulePath, configuredRuleContents)

			local configFile = path.join(testSubDir, ".config.luau")
			local configContents = ([[
		return {
			lute = {
				lint = {
					rulepaths = { %q },
					ruleconfigs = {
						["configuredRule"] = {
							ignores = { "**/ignoredDir/**" },
							options = {
								a = 1,
							}
						}
					}
				}
			}
		}
		]]):format(path.format(configuredRulePath))
			fs.writeStringToFile(configFile, configContents)

			local ignoredDir = path.join(testSubDir, "ignoredDir")
			local notIgnoredDir = path.join(testSubDir, "not_ignored")
			fs.createDirectory(ignoredDir)
			fs.createDirectory(notIgnoredDir)
			local ignoredFile = path.join(ignoredDir, "ignored.luau")
			local notIgnoredFile = path.join(notIgnoredDir, "valid.luau")
			local violatingContents = "print('hello world')"
			fs.writeStringToFile(ignoredFile, violatingContents)
			fs.writeStringToFile(notIgnoredFile, violatingContents)

			local result = runProcess({
				lutePath,
				"lint",
				"-c",
				path.format(configFile),
				path.format(testSubDir),
			})
			assert.eq(result.exitcode, 1) -- errors
			assert.strNotContains(result.stdout, "ignored.luau")
			assert.strContains(result.stdout, "valid.luau")
			assert.strContains(result.stdout, "Configured Rule Ran with options.a = 1") -- options are correctly passed through
		end
	)

	suite:case("emptyIfBlockBasic", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_if_block,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_if_block, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-2:4 ──
   │
 1 │ ╭ if true then
 2 │ │ end
   │ ╰────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyIfBlockWithNonEmptyBlock", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	print("hello")
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.empty_if_block,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_if_block, count = 0 },
			},
		})
	end)

	suite:case("emptyIfBlockWithEmptyElse", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	print("hello")
else
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_if_block,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_if_block, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-4:4 ──
   │
 1 │ ╭ if true then
 2 │ │     print("hello")
 3 │ │ else
 4 │ │ end
   │ ╰──────────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyIfBlockWithEmptyElseifs", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	print("hello")
elseif true then
elseif false then
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_if_block,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_if_block, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-5:4 ──
   │
 1 │ ╭ if true then
 2 │ │     print("hello")
 3 │ │ elseif true then
 4 │ │ elseif false then
 5 │ │ end
   │ ╰──────────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyIfBlockWithCommentsCommentsCountFalse", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	-- This is a comment
end

if false then
	-- Another comment
	-- More comments
else
	-- Comment in else
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_if_block,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_if_block, count = 2 },
				{
					expectedOutput = [[
violator.luau:1:1-3:4 ──
   │
 1 │ ╭ if true then
 2 │ │     -- This is a comment
 3 │ │ end
   │ ╰────────────────────────^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:5:1-10:4 ──
    │
 5  │ ╭ if false then
 6  │ │     -- Another comment
 7  │ │     -- More comments
 8  │ │ else
 9  │ │     -- Comment in else
 10 │ │ end
    │ ╰──────────────────────^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyIfBlockWithCommentsCommentsCountTrue", function(assert)
		local configContents = [[
return {
	lute = { lint = { ruleconfigs = {
		empty_if_block = {
			options = {
				comments_count = true,
			},
		},
	} } },
}
]]
		lintTestHelper(assert, {
			content = [[
if true then
	-- This is a comment
end

if false then
	-- comment
else
	-- Comment in else
end

if true then
	--comment
elseif true then
	-- Comment in elseif
elseif false then
	-- Comment in elseif
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.empty_if_block,
			disableDefaultLints = true,
			configContents = configContents,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_if_block, count = 0 },
			},
		})
	end)

	suite:case("globalFunctionInScopeWarnsInsideIf", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	function foo()
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.global_function_in_scope,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.global_function_in_scope, count = 1 },
			},
		})
	end)

	suite:case("globalFunctionInScopeWarnsInsideFunction", function(assert)
		lintTestHelper(assert, {
			content = [[
local function outer()
	function inner()
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.global_function_in_scope,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.global_function_in_scope, count = 1 },
			},
		})
	end)

	suite:case("globalFunctionInScopeAllowsTopLevel", function(assert)
		lintTestHelper(assert, {
			content = [[
function foo()
end

function bar()
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.global_function_in_scope,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.global_function_in_scope, count = 0 },
			},
		})
	end)

	suite:case("globalFunctionInScopeAllowsLocalFunctionNested", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	local function foo()
	end
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.global_function_in_scope,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.global_function_in_scope, count = 0 },
			},
		})
	end)

	suite:case("globalFunctionInScopeAllowsTableMethods", function(assert)
		lintTestHelper(assert, {
			content = [[
if true then
	local t = {}
	function t:foo()
	end
	function t.bar()
	end
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.global_function_in_scope,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.global_function_in_scope, count = 0 },
			},
		})
	end)

	suite:case("reassignedParameterBasic", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	x = 2
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.reassigned_parameter,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.reassigned_parameter, count = 1 },
				{
					expectedOutput = [[
violator.luau:2:2-7 ──
   │
 2 │     x = 2
   │     ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("reassignedParameterAllowsShadow", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	local x = 3
	x = 2
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.reassigned_parameter,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.reassigned_parameter, count = 0 },
			},
		})
	end)

	suite:case("reassignedParameterTriggersInDoBlock", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	do
		x = 2
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.reassigned_parameter,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.reassigned_parameter, count = 1 },
				{
					expectedOutput = [[
violator.luau:3:3-8 ──
   │
 3 │         x = 2
   │         ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("reassignedParameterTriggersOnCompoundAssign", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	x += 2
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.reassigned_parameter,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.reassigned_parameter, count = 1 },
				{
					expectedOutput = [[
violator.luau:2:2-8 ──
   │
 2 │     x += 2
   │     ^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("reassignedParameterTriggersInNestedFunction", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	local function _(y)
		x = 2
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.reassigned_parameter,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.reassigned_parameter, count = 1 },
				{
					expectedOutput = [[
violator.luau:3:3-8 ──
   │
 3 │         x = 2
   │         ^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	-- `y` triggers an unknown global type error here, but the point is to check that parameter scopes are correctly popped.
	suite:case("reassignedParameterAllowsPoppedScope", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	local function _(y)
	end
	y = 2
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.reassigned_parameter,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.reassigned_parameter, count = 0 },
			},
		})
	end)

	suite:case("luteLintCurrentDirFindsLuauFiles", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local violatorPath = path.format(path.join(testSubDir, "violator.luau"))
		fs.writeStringToFile(violatorPath, "local x = 1 / 0")

		local result = runProcess({ lutePath, "lint" }, path.format(testSubDir))

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
	end)

	suite:case("luteLintCurrentDirFindsLuaFiles", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local violatorPath = path.format(path.join(testSubDir, "violator.lua"))
		fs.writeStringToFile(violatorPath, "local x = 1 / 0")

		local result = runProcess({ lutePath, "lint" }, path.format(testSubDir))

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
	end)

	suite:case("luteLintCurrentDirRecursive", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local nestedDir = path.join(testSubDir, "nested")
		fs.createDirectory(testSubDir)
		fs.createDirectory(nestedDir)

		local violatorPath = path.format(path.join(nestedDir, "violator.luau"))
		fs.writeStringToFile(violatorPath, "local x = 1 / 0")

		local result = runProcess({ lutePath, "lint" }, path.format(testSubDir))

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
	end)

	suite:case("luteLintCurrentDirNoLuauFiles", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local result = runProcess({ lutePath, "lint" }, path.format(testSubDir))

		assert.eq(result.exitcode, 0)
	end)

	suite:case("outputFlagWritesTextToFile", function(assert)
		local violatorPath = path.format(path.join(tmpDir, "violator.luau"))
		local outputPath = path.format(path.join(tmpDir, "lint_output.txt"))
		fs.writeStringToFile(violatorPath, "local x = 1 / 0\n")

		local result = runProcess({
			lutePath,
			"lint",
			"-r",
			defaultRulesPaths.divide_by_zero,
			"--no-default-lints",
			"-o",
			outputPath,
			violatorPath,
		})

		assert.eq(result.exitcode, 1)
		assert.eq(fs.exists(outputPath), true)
		local outputContent = fs.readFileToString(outputPath)
		assert.strContains(outputContent, LINT_RULE_MESSAGES.divide_by_zero)
		assert.strNotContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
	end)

	suite:case("outputFlagWritesJsonToFile", function(assert)
		local violatorPath = path.format(path.join(tmpDir, "violator.luau"))
		local outputPath = path.format(path.join(tmpDir, "lint_output.json"))
		fs.writeStringToFile(violatorPath, "local x = 1 / 0\n")

		local result = runProcess({
			lutePath,
			"lint",
			"-r",
			defaultRulesPaths.divide_by_zero,
			"--no-default-lints",
			"-j",
			"-o",
			outputPath,
			violatorPath,
		})

		assert.eq(result.exitcode, 0)
		assert.eq(fs.exists(outputPath), true)
		local outputContent = fs.readFileToString(outputPath)
		assert.never.throws(function()
			json.deserialize(outputContent)
		end)
		assert.strContains(outputContent, "divide_by_zero")
		assert.strContains(outputContent, '"items"')
		assert.strNotContains(result.stdout, "divide_by_zero")
	end)

	suite:case("outputFlagStringInputWritesToFile", function(assert)
		local outputPath = path.format(path.join(tmpDir, "lint_string_output.txt"))

		local result = runProcess({
			lutePath,
			"lint",
			"-r",
			defaultRulesPaths.divide_by_zero,
			"--no-default-lints",
			"-s",
			"local x = 1 / 0",
			"-o",
			outputPath,
		})

		assert.eq(result.exitcode, 1)
		assert.eq(fs.exists(outputPath), true)
		local outputContent = fs.readFileToString(outputPath)
		assert.strContains(outputContent, LINT_RULE_MESSAGES.divide_by_zero)
		assert.strNotContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
	end)

	suite:case("outputFlagStringInputJsonWritesToFile", function(assert)
		local outputPath = path.format(path.join(tmpDir, "lint_string_json_output.json"))

		local result = runProcess({
			lutePath,
			"lint",
			"-r",
			defaultRulesPaths.divide_by_zero,
			"--no-default-lints",
			"-s",
			"local x = 1 / 0",
			"-j",
			"-o",
			outputPath,
		})

		assert.eq(result.exitcode, 0)
		assert.eq(fs.exists(outputPath), true)
		local outputContent = fs.readFileToString(outputPath)
		assert.never.throws(function()
			json.deserialize(outputContent)
		end)
		assert.strContains(outputContent, "divide_by_zero")
		assert.strNotContains(result.stdout, "divide_by_zero")
	end)
end)

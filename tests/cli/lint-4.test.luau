local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local test = require("@std/test")
local lintFixture = require("./lint/fixture")

local lutePath = lintFixture.lutePath
local defaultRulesPaths = lintFixture.defaultRulesPaths
local LINT_RULE_MESSAGES = lintFixture.LINT_RULE_MESSAGES

test.suite("lute lint", function(suite)
	local fixture = lintFixture.new("lint-4", suite)
	local tmpDir = fixture.tmpDir
	local runProcess = fixture.runProcess
	local lintTestHelper = fixture.lintTestHelper

	suite:case("unusedVariableWithCustomWriteOnlyApiNestedIndexExprAccess", function(assert)
		lintTestHelper(assert, {
			content = [[
local buffer = {}
fs["write"](buffer, "content")
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["unused_variable"] = {
					options = {
						["fs.write"] = { 1 }
					}
				}
			}
		}
	}
}
			]],
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-13 ──
   │
 1 │ local buffer = {}
   │       ^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableWithMultipleWriteOnlyArgs", function(assert)
		lintTestHelper(assert, {
			content = [[
local a = {}
local b = {}
myMultiWrite(a, b, "data")
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["unused_variable"] = {
					options = {
						myMultiWrite = { 1, 2 }
					}
				}
			}
		}
	}
}
			]],
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 2,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local a = {}
   │       ^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:2:7-8 ──
   │
 2 │ local b = {}
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableWithWriteOnlyArgAtPosition2", function(assert)
		lintTestHelper(assert, {
			content = [[
local config = "read"
local output = {}
myFunc(config, output)
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["unused_variable"] = {
					options = {
						myFunc = { 2 }
					}
				}
			}
		}
	}
}
			]],
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:2:7-13 ──
   │
 2 │ local output = {}
   │       ^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableWithDeepNestingErrors", function(assert)
		lintTestHelper(assert, {
			content = "local x = 1",
			expectedExitCode = 2,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["unused_variable"] = {
					options = {
						["deeply.nested.api"] = { 1 }
					}
				}
			}
		}
	}
}
			]],
			outputExpectations = {
				{
					expectedOutput = "Invalid API 'deeply.nested.api' in options. Only APIs up to 2 levels deep are supported.",
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableWithConflictingApiDefinitionsErrors", function(assert)
		lintTestHelper(assert, {
			content = "local x = 1",
			expectedExitCode = 2,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["unused_variable"] = {
					options = {
						myApi = { 1 },
						["myApi.nested"] = { 1 }
					}
				}
			}
		}
	}
}
			]],
			outputExpectations = {
				{
					expectedOutput = "API 'myApi' is already defined as part of a write-only API, so 'myApi' cannot be added as a write-only API.",
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableRegressionTest", function(assert)
		lintTestHelper(assert, {
			content = [[
local A = {}
local _ = require(A.Index)
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
		})
	end)

	suite:case("unusedVariableIfLocalUsed", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
if local v = t.x then
	print(v)
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 0 },
			},
		})
	end)

	suite:case("unusedVariableIfLocalUnused", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
if local v = t.x then
	print("found")
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 1 },
				{ expectedOutput = "violator.luau:2:10-11 ──", count = 1 },
			},
		})
	end)

	suite:case("unusedVariableIfConstUsed", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
if const v = t.x then
	print(v)
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 0 },
			},
		})
	end)

	suite:case("unusedVariableElseifLocalUnused", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
if t.x == nil then
	print("nil")
elseif local v = t.x then
	print("found")
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 1 },
				{ expectedOutput = "violator.luau:4:14-15 ──", count = 1 },
			},
		})
	end)

	suite:case("unusedVariableIfLocalScopedToThenBlock", function(assert)
		lintTestHelper(assert, {
			content = [[
local v = 1
local t = { x = 2 }
if local v = t.x then
	print(v)
else
	print(v)
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 0 },
			},
		})
	end)

	suite:case("unusedVariableIfLocalExprUsed", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
local y = if local v = t.x then v else 0
print(y)
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 0 },
			},
		})
	end)

	suite:case("unusedVariableIfLocalExprUnused", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
local y = if local v = t.x then 5 else 0
print(y)
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 1 },
				{ expectedOutput = "violator.luau:2:20-21 ──", count = 1 },
			},
		})
	end)

	suite:case("unusedVariableElseifLocalExprUnused", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = { x = 1 }
local y = if t.x == nil then -1 elseif local v = t.x then 5 else 0
print(y)
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 1 },
				{ expectedOutput = "violator.luau:2:46-47 ──", count = 1 },
			},
		})
	end)

	suite:case("throwsErrorWhenConfigHasInvalidGlobals", function(assert)
		local err = lintTestHelper(assert, {
			content = "",
			configContents = [[
			return {
				lute = {
					lint = {
						globals = "should be table"
					}
				}
			}
		]],
			expectedExitCode = 1,
			returnStdErr = true,
		})
		assert.strContains(err, "config.lute.lint.globals must be a table with string keys")
	end)

	suite:case("throwsErrorWhenConfigHasInvalidIgnores", function(assert)
		local err = lintTestHelper(assert, {
			content = "",
			configContents = [[
			return {
				lute = {
					lint = {
						ignores = "should be table"
					}
				}
			}
		]],
			expectedExitCode = 1,
			returnStdErr = true,
		})
		assert.strContains(err, "config.lute.lint.ignores must be an array of filepath globs")
	end)

	suite:case("throwsErrorWhenConfigHasInvalidRulePaths", function(assert)
		local err = lintTestHelper(assert, {
			content = "",
			configContents = [[
			return {
				lute = {
					lint = {
						rulepaths = "should be table"
					}
				}
			}
		]],
			expectedExitCode = 1,
			returnStdErr = true,
		})
		assert.strContains(err, "config.lute.lint.rulepaths must be an array of filepath globs")
	end)

	suite:case("throwsErrorWhenConfigHasInvalidRuleConfigs", function(assert)
		local err = lintTestHelper(assert, {
			content = "",
			configContents = [[
			return {
				lute = {
					lint = {
						ruleconfigs = "should be table"
					}
				}
			}
		]],
			expectedExitCode = 1,
			returnStdErr = true,
		})
		assert.strContains(err, "config.lute.lint.ruleconfigs must be a table with string keys")
	end)

	suite:case("luteLintAccountsForConfiguredIgnoresConfigPassedAsArg", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local ignoredFile = path.join(testSubDir, "ignored.luau")
		local notIgnoredFile = path.join(testSubDir, "valid.luau")
		local violatingContents = [[
			a = b
			b = a
			c = 1 / 0
		]]
		fs.writeStringToFile(ignoredFile, violatingContents)
		fs.writeStringToFile(notIgnoredFile, violatingContents)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
		return {
			lute = {
				lint = {
					ignores = { "**/ignored.luau" }
				}
			}
		}
		]]
		fs.writeStringToFile(configFile, configContents)

		local result = runProcess({ lutePath, "lint", "-c", path.format(configFile), path.format(testSubDir) })
		assert.eq(result.exitcode, 1) -- errors but ONLY from valid.luau
		assert.strNotContains(result.stdout, "ignored.luau")
		assert.strContains(result.stdout, "valid.luau")
	end)

	suite:case("luteLintAccountsForConfiguredIgnoresConfigAutoDetected", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local ignoredFile = path.join(testSubDir, "ignored.luau")

		local violatingContents = [[
			a = b
			b = a
			c = 1 / 0
		]]
		fs.writeStringToFile(ignoredFile, violatingContents)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
		return {
			lute = {
				lint = {
					ignores = { "**/ignored.luau" }
				}
			}
		}
		]]
		fs.writeStringToFile(configFile, configContents)

		local result = runProcess({ lutePath, "lint", path.format(testSubDir) }, path.format(testSubDir))
		assert.eq(result.exitcode, 0) -- no errors
		assert.strNotContains(result.stdout, "almost_swapped")
		assert.strNotContains(result.stdout, "divide_by_zero")
	end)

	suite:case("luteLintConfiguredIgnoresSupplementNotOverrideExistingGitignores", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local ignoredFile = path.join(testSubDir, "ignored.luau")
		local notIgnoredFile = path.join(testSubDir, "valid.luau")
		local violatingContents = "c = 1 / 0"
		fs.writeStringToFile(ignoredFile, violatingContents)
		fs.writeStringToFile(notIgnoredFile, violatingContents)

		local gitIgnore = path.join(testSubDir, ".gitignore") -- gitignore `valid.luau`
		fs.writeStringToFile(
			gitIgnore,
			[[
**/valid.luau
		]]
		)

		local configFile = path.join(testSubDir, ".config.luau") --  configure ignore of `ignored.luau`
		local configContents = [[
		return {
			lute = {
				lint = {
					ignores = { "**/ignored.luau" }
				}
			}
		}
		]]
		fs.writeStringToFile(configFile, configContents)

		local result = runProcess({ lutePath, "lint", "-c", path.format(configFile), path.format(testSubDir) })
		assert.eq(result.exitcode, 0) -- no errors bc we ignore BOTH files in the dir
		assert.strNotContains(result.stdout, "almost_swapped")
		assert.strNotContains(result.stdout, "divide_by_zero")
	end)

	suite:case("luteLintSupportsConfiguredDirectoryIgnores", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		-- Create a nested directory structure with violating files
		local nestedDir = path.join(testSubDir, "shouldBeIgnored")
		fs.createDirectory(nestedDir)

		local file1 = path.join(nestedDir, "file1.luau")
		local file2 = path.join(nestedDir, "file2.luau")
		local file3 = path.join(testSubDir, "notIgnored.luau")

		local violatingContents = [[
			a = b
			b = a
			c = 1 / 0
		]]
		fs.writeStringToFile(file1, violatingContents)
		fs.writeStringToFile(file2, violatingContents)
		fs.writeStringToFile(file3, violatingContents)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
		return {
			lute = {
				lint = {
					ignores = { "**/shouldBeIgnored/**" }
				}
			}
		}
		]]
		fs.writeStringToFile(configFile, configContents)

		local result = runProcess({ lutePath, "lint", "-c", path.format(configFile), path.format(testSubDir) })
		assert.eq(result.exitcode, 1) -- errors but ONLY from notIgnored.luau

		-- Should NOT contain violations from the ignored directory
		assert.strNotContains(result.stdout, "file1.luau")
		assert.strNotContains(result.stdout, "file2.luau")

		-- Should contain violations from the non-ignored file
		assert.strContains(result.stdout, "notIgnored.luau")
		assert.strContains(result.stdout, "divide_by_zero")
		assert.strContains(result.stdout, "almost_swapped")
	end)

	suite:case("luteLintHandlesIgnoresWithRelativeConfigPath", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local ignoredFile = path.join(testSubDir, "ignored.luau")
		local notIgnoredFile = path.join(testSubDir, "valid.luau")
		local violatingContents = [[
			a = b
			b = a
			c = 1 / 0
		]]
		fs.writeStringToFile(ignoredFile, violatingContents)
		fs.writeStringToFile(notIgnoredFile, violatingContents)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
		return {
			lute = {
				lint = {
					ignores = { "**/ignored.luau" }
				}
			}
		}
		]]
		fs.writeStringToFile(configFile, configContents)

		-- Pass config as a relative path, setting cwd to ensure relative config path is correct
		local result = runProcess({ lutePath, "lint", "-c", ".config.luau", "." }, path.format(testSubDir))
		assert.eq(result.exitcode, 1) -- errors but ONLY from valid.luau
		assert.strNotContains(result.stdout, "ignored.luau")
		assert.strContains(result.stdout, "valid.luau")
	end)

	suite:case("luteLintHandlesIgnoresWithAbsoluteConfigPath", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local ignoredFile = path.join(testSubDir, "ignored.luau")
		local notIgnoredFile = path.join(testSubDir, "valid.luau")
		local violatingContents = [[
			a = b
			b = a
			c = 1 / 0
		]]
		fs.writeStringToFile(ignoredFile, violatingContents)
		fs.writeStringToFile(notIgnoredFile, violatingContents)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
		return {
			lute = {
				lint = {
					ignores = { "**/ignored.luau" }
				}
			}
		}
		]]
		fs.writeStringToFile(configFile, configContents)

		-- Pass config as an absolute path, with cwd set to a different directory (homedir)
		local result = runProcess({ lutePath, "lint", "-c", path.format(configFile), path.format(testSubDir) })
		assert.eq(result.exitcode, 1) -- errors but ONLY from valid.luau
		assert.strNotContains(result.stdout, "ignored.luau")
		assert.strContains(result.stdout, "valid.luau")
	end)

	suite:case("luteLintPassesContextThroughToRules", function(assert)
		-- custom rule that returns violating with globals and options in the message
		local customRuleContents = [[
			return {
				name = "testRule",
				lint = function(cst, sourcepath, context)
					return {
						{
							lintname = "testRule",
							location = cst.location,
							severity = "warn",
							message = `Globals: {context.globals["testGlobal"]} Options: {context.options["testOption"]}`
						}
					}
				end
			}
		]]

		local configContents = [[
		return {
			lute = {
				lint = {
					globals = {
						["testGlobal"] = 1,
					},
					ruleconfigs = {
						["testRule"] = {
							options = {
								["testOption"] = "nice",
							}
						}
					}
				}
			}
		}
		]]

		lintTestHelper(assert, {
			content = "local x = 1",
			expectedExitCode = 1,
			customRuleContents = customRuleContents,
			configContents = configContents,
			disableDefaultLints = true,
			outputExpectations = { { expectedOutput = "Globals: 1 Options: nice", count = 1 } },
		})
	end)

	suite:case("luteLintPassesEofTokenToRules", function(assert)
		-- custom rule that reports each comment after the last statement
		local customRuleContents = [[
			return {
				name = "trailingComments",
				lint = function(cst, sourcepath, context)
					local violations = {}
					for _, trivia in context.eof.leadingTrivia do
						if trivia.tag == "comment" then
							table.insert(violations, {
								lintname = "trailingComments",
								location = trivia.location,
								severity = "warning",
								message = `Trailing comment: {trivia.text}`,
								sourcepath = sourcepath,
							})
						end
					end
					return violations
				end
			}
		]]

		lintTestHelper(assert, {
			content = "local _x = 1\n-- first\n-- second\n",
			expectedExitCode = 1,
			customRuleContents = customRuleContents,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = "Trailing comment: -- first", count = 1 },
				{ expectedOutput = "Trailing comment: -- second", count = 1 },
				{ expectedOutput = "Error applying lint rule", count = 0 },
			},
		})
	end)

	suite:case("luteLintAccountsForRuleSpecificIgnores", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local violatorFile = path.join(testSubDir, "violator.luau")
		fs.writeStringToFile(
			violatorFile,
			[[
		local x = 1 / 0
		local a, b
		a = b
		b = a
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["divide_by_zero"] = {
					ignores = { "**/violator.luau" }
				}
			}
		}
	}
}
]]
		fs.writeStringToFile(configFile, configContents)

		-- assert that violations are present without config
		local result = runProcess({ lutePath, "lint", path.format(violatorFile) }, path.format(process.homedir()))
		assert.eq(result.exitcode, 1) -- should be violations
		assert.strContains(result.stdout, "violator.luau")
		assert.strContains(result.stdout, "[divide_by_zero]")
		assert.strContains(result.stdout, "[almost_swapped]")

		-- with config, there should be violations but NOT for divide_by_zero
		result = runProcess(
			{ lutePath, "lint", "-c", path.format(configFile), path.format(violatorFile) },
			path.format(process.homedir())
		)
		assert.eq(result.exitcode, 1)
		assert.strNotContains(result.stdout, "[divide_by_zero]")
		assert.strContains(result.stdout, "[almost_swapped]")
	end)

	suite:case("luteLintAccountsForRuleSpecificDirectoryIgnores", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		fs.createDirectory(testSubDir)

		local ignoredDir = path.join(testSubDir, "ignoredDir")
		fs.createDirectory(ignoredDir)

		local ignoredFile = path.join(ignoredDir, "violator.luau")
		local notIgnoredFile = path.join(testSubDir, "nonIgnored.luau")

		local violatingContents = [[
local x = 1 / 0
local a, b
a = b
b = a
]]
		fs.writeStringToFile(ignoredFile, violatingContents)
		fs.writeStringToFile(notIgnoredFile, violatingContents)

		local configFile = path.join(testSubDir, ".config.luau")
		local configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				["divide_by_zero"] = {
					ignores = { "**/ignoredDir/**" }
				}
			}
		}
	}
}
]]
		fs.writeStringToFile(configFile, configContents)

		local result = runProcess({ lutePath, "lint", "-c", path.format(configFile), path.format(testSubDir) })
		assert.eq(result.exitcode, 1)

		-- Both files should still report almost_swapped (the non-ignored rule)
		assert.strContains(result.stdout, "[almost_swapped]", 2)

		-- Only 1 divide_by_zero: from the non-ignored file, not from ignoredDir
		assert.strContains(result.stdout, "[divide_by_zero]", 1)
		assert.strContains(result.stdout, "nonIgnored.luau:1:11-16") -- the non-ignored file's violation
	end)

	suite:case("defaultRulesConfiguredWithOffDoNotRun", function(assert)
		local violationContents = [[
			a = b
			b = a
		]]

		local configContents = [[
		return {
			lute = {
				lint = {
					ruleconfigs = {
						["almost_swapped"] = {
							off = true,
						}
					}
				}
			}
		}
		]]

		lintTestHelper(assert, {
			content = violationContents,
			expectedExitCode = 0,
			configContents = configContents,
			outputExpectations = { { expectedOutput = LINT_RULE_MESSAGES.almost_swapped, count = 0 } },
		})
	end)
end)

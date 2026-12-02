local test = require("@std/test")
local lintFixture = require("./lint/fixture")

local defaultRulesPaths = lintFixture.defaultRulesPaths
local LINT_RULE_MESSAGES = lintFixture.LINT_RULE_MESSAGES

test.suite("lute lint", function(suite)
	local fixture = lintFixture.new("lint-3", suite)
	local lintTestHelper = fixture.lintTestHelper

	suite:case("unusedVariable1", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 3
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 3
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable2", function(assert)
		lintTestHelper(assert, {
			content = [[
local _ = 3
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable3", function(assert)
		lintTestHelper(assert, {
			content = [[
for i = 3, 4 do
	print(3)
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:5-6 ──
   │
 1 │ for i = 3, 4 do
   │     ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable4", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = {1, 2, 3}
for i, v in t do
	print(3)
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 2,
				},
				{
					expectedOutput = [[
violator.luau:2:5-6 ──
   │
 2 │ for i, v in t do
   │     ^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:2:8-9 ──
   │
 2 │ for i, v in t do
   │        ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable5", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
x = x + 1
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable6", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
local y = 5
y, x = y, x + 1
print(y)
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable7", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
x = x + 1
print(x)
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable8", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
x += 1
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable9", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
x += 1
print(x)
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable10", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
x += 1
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable11", function(assert)
		lintTestHelper(assert, {
			content = [[
local function _(x)
	return nil
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:18-19 ──
   │
 1 │ local function _(x)
   │                  ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable12", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
function x()
	return 5
end
x()
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable13", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
local x = 5
print(x)
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable14", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
local function x()
	return 5
end
x()
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 4
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable15", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 4
local x = 5 + x
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:2:7-8 ──
   │
 2 │ local x = 5 + x
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable16", function(assert)
		lintTestHelper(assert, {
			content = [[
local lib = require("whatever")
local _x : lib.num = 3
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable17", function(assert)
		lintTestHelper(assert, {
			content = [[
for k, v in t do
	t1[k] = v
end
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable18", function(assert)
		lintTestHelper(assert, {
			content = [[
return {
	add = function(a, b)
		return a + b
	end,
}
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
				{ expectedOutput = "Local variable not found in any scope", count = 0 },
			},
		})
	end)

	suite:case("unusedVariable19", function(assert)
		lintTestHelper(assert, {
			content = [[
local T = {}
function T:new()
	self.hello = "world"
end
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{ expectedOutput = "Local variable not found in any scope", count = 0 },
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local T = {}
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable20", function(assert)
		lintTestHelper(assert, {
			content = [[
local a, b = foo()
a, b = foo()
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 2,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local a, b = foo()
   │       ^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:10-11 ──
   │
 1 │ local a, b = foo()
   │          ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable21", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 3
local y = 1
y = 3, x
print(y)
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local x = 3
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariable22", function(assert)
		lintTestHelper(assert, {
			content = [[
repeat
	local x = 1
until x == 1
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = "Local variable not found in any scope", count = 0 },
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable23", function(assert)
		lintTestHelper(assert, {
			content = [=[
for i = 0, num - 1 do
	t.table[lengths[off + i]] += 1
end
    ]=],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariable24", function(assert)
		lintTestHelper(assert, {
			content = [=[
function foo(t: { num: number })
	t.num = 3
end
    ]=],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 0,
				},
			},
		})
	end)

	suite:case("unusedVariableConst", function(assert)
		lintTestHelper(assert, {
			content = [[
const x = 3
    ]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ const x = 3
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableConstUsed", function(assert)
		lintTestHelper(assert, {
			content = [[
const x = 3

print(x)
    ]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 0 },
				{ expectedOutput = "Error applying lint rule", count = 0 },
			},
		})
	end)

	suite:case("unusedVariableWithTableInsertDefaultWriteOnlyApi", function(assert)
		lintTestHelper(assert, {
			content = [[
local t = {}
table.insert(t, 1)
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{
					expectedOutput = LINT_RULE_MESSAGES.unused_variable,
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:1:7-8 ──
   │
 1 │ local t = {}
   │       ^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableWithCustomWriteOnlyApiSingleLevel", function(assert)
		lintTestHelper(assert, {
			content = [[
local output = {}
myWrite(output, "data")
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
						myWrite = { 1 }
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
 1 │ local output = {}
   │       ^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("unusedVariableWithCustomWriteOnlyApiNested", function(assert)
		lintTestHelper(assert, {
			content = [[
local buffer = {}
fs.write(buffer, "content")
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
end)

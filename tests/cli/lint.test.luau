local fs = require("@std/fs")
local json = require("@std/json")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local tableext = require("@std/tableext")
local test = require("@std/test")
local testTypes = require("@std/test/types")
local testutil = require("../testutil")

local lutePath = path.format(process.execPath())
local tmpDir = path.join(system.tmpdir(), `lute-lint-{process.pid()}`)
local rulesDir = path.format(path.join(tmpDir, "lints"))
local defaultRulesFolder = path.format(path.join(process.cwd(), "lute", "cli", "commands", "lint", "rules"))
local defaultRulesPaths = {
	almost_swapped = path.format(path.join(defaultRulesFolder, "almost_swapped.luau")),
	constant_table_comparison = path.format(path.join(defaultRulesFolder, "constant_table_comparison.luau")),
	divide_by_zero = path.format(path.join(defaultRulesFolder, "divide_by_zero.luau")),
	duplicate_keys = path.format(path.join(defaultRulesFolder, "duplicate_keys.luau")),
	empty_if_block = path.format(path.join(defaultRulesFolder, "empty_if_block.luau")),
	empty_loop = path.format(path.join(defaultRulesFolder, "empty_loop.luau")),
	global_function_in_scope = path.format(path.join(defaultRulesFolder, "global_function_in_scope.luau")),
	if_same_then_else = path.format(path.join(defaultRulesFolder, "if_same_then_else.luau")),
	ifs_same_cond = path.format(path.join(defaultRulesFolder, "ifs_same_cond.luau")),
	no_any = path.format(path.join(defaultRulesFolder, "no_any.luau")),
	parenthesized_conditions = path.format(path.join(defaultRulesFolder, "parenthesized_conditions.luau")),
	prefer_const = path.format(path.join(defaultRulesFolder, "prefer_const.luau")),
	suspicious_reverse_loop = path.format(path.join(defaultRulesFolder, "suspicious_reverse_loop.luau")),
	unused_variable = path.format(path.join(defaultRulesFolder, "unused_variable.luau")),
	reassigned_parameter = path.format(path.join(defaultRulesFolder, "reassigned_parameter.luau")),
}

local LINT_RULE_MESSAGES = {
	almost_swapped = "warning[almost_swapped]: This looks like a failed attempt to swap.",
	constant_table_comparison = "warning[constant_table_comparison]: Comparing a table reference to a table literal will always evaluate to `false`.",
	divide_by_zero = "warning[divide_by_zero]: Dividing by zero will always result in NaN, inf, or -inf, consider using `math.huge` here instead.",
	duplicate_keys = "warning[duplicate_keys]: Duplicate keys in table literals will result in only the last one being included.",
	empty_if_block = "warning[empty_if_block]: This `if` block is empty. Consider removing it or adding to it.",
	empty_loop = "warning[empty_loop]: This loop block is empty. Consider removing it or adding to it.",
	global_function_in_scope = "warning[global_function_in_scope]: Non-local function declaration found inside a nested scope. Use 'local function' instead, or move this to the top level.",
	if_same_then_else = "warning[if_same_then_else]: This branch has the same body as an earlier branch of the same `if`. Combine the conditions or change one of the bodies.",
	ifs_same_cond = "warning[ifs_same_cond]: This `elseif` has the same condition as an earlier branch, so it never runs. Remove it or change the condition.",
	no_any = "warning[no_any]: Consider using `unknown` instead of `any` as a type-safe alternative that requires narrowing before use.",
	parenthesized_conditions = "info[parenthesized_conditions]: Luau doesn't require parentheses around conditions. You can remove them for readability.",
	prefer_const = "info[prefer_const]: This binding is never reassigned. Declare it with `const` instead of `local`.",
	suspicious_reverse_loop = "warning[suspicious_reverse_loop]: This loop runs at most once. Add a step of `-1` to iterate backwards.",
	unused_variable = "warning[unused_variable]: This variable is unused. Prefix its name with '_' to indicate that it is intentionally unused.",
	reassigned_parameter = "warning[reassigned_parameter]: Did you mean to reassign to a function parameter?",
}

local USAGE = "Usage: lute lint [options] [paths...]"

const alwaysErrorsRule = [[
return table.freeze({
	name = "AlwaysErrors",
	lint = function(cst, sourcepath)
		error("This rule always errors")
	end,
})
]]

local LUAURC_CONTENT = [[
{
    "aliases": {
        "lint": "@std/commands/lint/types"
    }
}
]]

local function runProcess(args: { string }, cwd: string?): process.ProcessResult
	local result = process.run(args, { cwd = cwd or path.format(tmpDir) })
	result.stdout = testutil.normalizeLineEndings(result.stdout)
	result.stderr = testutil.normalizeLineEndings(result.stderr)
	return result
end

type lintTestParams = {
	content: string,
	expectedExitCode: number,
	returnStdErr: true?,
	rulePath: string?,
	customRuleContents: string?,
	expectedAutofixContents: string?,
	disableDefaultLints: true?,
	configContents: string?,
	extraOptions: { string }?,
	outputExpectations: { { expectedOutput: string, count: number? } }?,
}

local function lintTestHelper(assert: testTypes.Asserts, params: lintTestParams): string
	-- Setup
	-- Create a file that violates the rule
	local violatorPath = path.format(path.join(tmpDir, "violator.luau"))
	fs.writeStringToFile(violatorPath, params.content)

	-- Do
	local lintArgs = { lutePath, "lint" }

	if params.rulePath and params.customRuleContents then
		error("Cannot specify both rulePath and customRuleContents")
	elseif params.rulePath then
		table.insert(lintArgs, "-r")
		table.insert(lintArgs, params.rulePath)
	elseif params.customRuleContents then
		local customRulePath = path.format(path.join(tmpDir, "custom_rule.luau"))
		fs.writeStringToFile(customRulePath, params.customRuleContents)
		table.insert(lintArgs, "-r")
		table.insert(lintArgs, customRulePath)
	end

	if params.expectedAutofixContents then
		table.insert(lintArgs, "--auto-fix")
	end

	if params.disableDefaultLints then
		table.insert(lintArgs, "--no-default-lints")
	end

	-- Create a config file if specified
	if params.configContents then
		local configPath = path.format(path.join(tmpDir, ".config.luau"))
		fs.writeStringToFile(configPath, params.configContents)
		table.insert(lintArgs, "-c")
		table.insert(lintArgs, configPath)
	end

	if params.extraOptions then
		tableext.extend(lintArgs, params.extraOptions)
	end

	table.insert(lintArgs, violatorPath)

	local result = runProcess(lintArgs)

	-- Check
	assert.eq(result.exitcode, params.expectedExitCode)

	if params.expectedAutofixContents then
		local fixedContents = fs.readFileToString(violatorPath)
		assert.eq(fixedContents, params.expectedAutofixContents)
	end

	if params.outputExpectations then
		for _, expectation in params.outputExpectations do
			if expectation.count == 0 then
				assert.strNotContains(result.stdout, expectation.expectedOutput)
			else
				assert.strContains(result.stdout, expectation.expectedOutput, expectation.count)
			end
		end
	end

	return if params.returnStdErr then result.stderr else result.stdout
end

test.suite("lute lint", function(suite)
	suite:beforeAll(function()
		fs.createDirectory(tmpDir)
	end)

	suite:afterAll(function()
		fs.removeDirectory(tmpDir, { recursive = true })
	end)

	suite:beforeEach(function()
		-- A test that creates rulesDir which fails won't cleanup after itself
		if fs.exists(rulesDir) then
			fs.removeDirectory(rulesDir, { recursive = true })
		end

		local modulePath = path.join(tmpDir, "module")
		if fs.exists(modulePath) then
			fs.removeDirectory(modulePath, { recursive = true })
		end
	end)

	suite:afterEach(function()
		local configPath = path.format(path.join(tmpDir, ".config.luau"))
		if fs.exists(configPath) then
			fs.remove(configPath)
		end
	end)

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
		assert.strContains(
			result.stdout,
			"These rules run alongside the default rules, unless --no-default-lints is passed."
		)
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

	suite:case("divideByZeroMessageMatchesResult", function(assert)
		lintTestHelper(assert, {
			content = [[
local _inf = 1 / 0
local _negInf = -3 // 0
local _nan = 0 / 0
local _rem = 4 % 0
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.divide_by_zero,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.divide_by_zero, count = 1 },
				{
					expectedOutput = "Dividing by zero will always result in NaN, inf, or -inf, consider using `-math.huge` here instead.",
					count = 1,
				},
				{
					expectedOutput = "Dividing by zero will always result in NaN, inf, or -inf, consider using `math.nan` here instead.",
					count = 2,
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

		local result = runProcess({ lutePath, "lint", lintee })

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stdout, "Error linting file")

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
                    "message": "Dividing by zero will always result in NaN, inf, or -inf, consider using `math.huge` here instead.",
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
        "message": "Dividing by zero will always result in NaN, inf, or -inf, consider using `math.huge` here instead.",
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

	suite:case("unusedVariableWhileLocalUsed", function(assert)
		lintTestHelper(assert, {
			content = [[
local function nextItem(): number?
	return nil
end
while local v = nextItem() do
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

	suite:case("unusedVariableWhileLocalUnused", function(assert)
		lintTestHelper(assert, {
			content = [[
local function nextItem(): number?
	return nil
end
while local v = nextItem() do
	print("found")
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 1 },
				{ expectedOutput = "violator.luau:4:13-14 ──", count = 1 },
			},
		})
	end)

	suite:case("unusedVariableWhileLocalAnnotatedUsed", function(assert)
		lintTestHelper(assert, {
			content = [[
local function nextItem(): number?
	return nil
end
while local v: number = nextItem() do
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

	suite:case("unusedVariableWhileLocalScopedToBody", function(assert)
		lintTestHelper(assert, {
			content = [[
local v = 1
local function step(n: number): number?
	return if n < 3 then n + 1 else nil
end
while local v = step(v) do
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

	suite:case("unusedVariableWhileLocalShadowsUnusedOuter", function(assert)
		lintTestHelper(assert, {
			content = [[
local v = 1
local function nextItem(): number?
	return nil
end
while local v = nextItem() do
	print(v)
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.unused_variable,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.unused_variable, count = 1 },
				{ expectedOutput = "violator.luau:1:7-8 ──", count = 1 },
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
			expectedExitCode = 2,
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
			expectedExitCode = 2,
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
			expectedExitCode = 2,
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
			expectedExitCode = 2,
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

	suite:case("luteLintAppliesCumulativeOverridesByPath", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		local legacyDir = path.join(sourceDir, "legacy")
		local unmatchedDir = path.join(sourceDir, "unmatched")
		fs.createDirectory(testSubDir)
		fs.createDirectory(sourceDir)
		fs.createDirectory(legacyDir)
		fs.createDirectory(unmatchedDir)

		local legacyFile = path.join(legacyDir, "file.luau")
		local unmatchedFile = path.join(unmatchedDir, "file.luau")
		fs.writeStringToFile(legacyFile, "print('legacy')")
		fs.writeStringToFile(unmatchedFile, "print('unmatched')")

		local customRulePath = path.join(testSubDir, "customRule.luau")
		fs.writeStringToFile(
			customRulePath,
			[[
return {
	name = "customRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "customRule",
				severity = "warning",
				message = `mode={context.globals.mode} flag={context.options.flag}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			globals = {
				mode = "base",
			},
			ruleconfigs = {
				customRule = {
					options = {
						flag = "base",
					},
				},
			},
			overrides = {
				{
					paths = { "**/legacy/**" },
					globals = {
						mode = "legacy",
					},
					ruleconfigs = {
						customRule = {
							severity = "error",
							options = {
								flag = "legacy",
							},
						},
					},
				},
				{
					paths = { "**/legacy/file.luau" },
					globals = {
						mode = "final",
					},
					ruleconfigs = {
						customRule = {
							options = {
								flag = "final",
							},
						},
					},
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(customRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "error[customRule]: mode=final flag=final", 1)
		assert.strContains(result.stdout, "warning[customRule]: mode=base flag=base", 1)
		assert.strNotContains(result.stdout, "mode=legacy flag=legacy")
	end)

	suite:case("luteLintMatchesOverridePathsRelativeToConfig", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		for _, file in { "legacy/file.luau", "other/file.luau" } do
			local filePath = path.join(sourceDir, file)
			fs.createDirectory(path.dirname(filePath), { makeParents = true })
			fs.writeStringToFile(filePath, "print('hello')")
		end

		local customRulePath = path.join(testSubDir, "customRule.luau")
		fs.writeStringToFile(
			customRulePath,
			[[
return {
	name = "customRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "customRule",
				severity = "warning",
				message = `mode={context.globals.mode}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			globals = { mode = "base" },
			overrides = {
				{ paths = { "src/legacy/**" }, globals = { mode = "legacy" } },
			},
		}
	}
}
]]
		)

		-- the same result whether lint runs from the config's directory or below it with relative paths
		local runs = {
			{ cwd = testSubDir, config = path.format(configFile), target = path.format(sourceDir) },
			{ cwd = sourceDir, config = "../.config.luau", target = "." },
		}
		for _, run in runs do
			local result = runProcess({
				lutePath,
				"lint",
				"--no-default-lints",
				"-r",
				path.format(customRulePath),
				"-c",
				run.config,
				run.target,
			}, path.format(run.cwd))

			assert.eq(result.exitcode, 1)
			assert.strContains(result.stdout, "warning[customRule]: mode=legacy", 1)
			assert.strContains(result.stdout, "warning[customRule]: mode=base", 1)
		end
	end)

	suite:case("luteLintOverrideCanTurnRuleOff", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		for _, file in { "legacy/file.luau", "other/file.luau" } do
			local filePath = path.join(sourceDir, file)
			fs.createDirectory(path.dirname(filePath), { makeParents = true })
			fs.writeStringToFile(filePath, "print('file')")
		end

		local customRulePath = path.join(testSubDir, "customRule.luau")
		fs.writeStringToFile(
			customRulePath,
			[[
return {
	name = "customRule",
	lint = function(cst, sourcepath)
		return {
			{
				lintname = "customRule",
				severity = "warning",
				message = "customRule",
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			overrides = {
				{
					paths = { "**/legacy/**" },
					ruleconfigs = {
						customRule = { off = true },
					},
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(customRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "warning[customRule]", 1)
		assert.strContains(result.stdout, "other", 1)
		assert.strNotContains(result.stdout, "legacy")
	end)

	suite:case("luteLintAppliesNestedOverridesWhereEveryLevelMatches", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		for _, file in { "a/legacy.luau", "a/other.luau", "b/legacy.luau" } do
			local filePath = path.join(sourceDir, file)
			fs.createDirectory(path.dirname(filePath), { makeParents = true })
			fs.writeStringToFile(filePath, "print('hello')")
		end

		local customRulePath = path.join(testSubDir, "customRule.luau")
		fs.writeStringToFile(
			customRulePath,
			[[
return {
	name = "customRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "customRule",
				severity = "warning",
				message = `mode={context.globals.mode}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			globals = { mode = "base" },
			overrides = {
				{
					paths = { "**/a/*.luau" },
					globals = { mode = "a" },
					overrides = {
						{
							paths = { "**/legacy.luau" },
							ruleconfigs = { customRule = { severity = "error" } },
							overrides = {
								{ paths = { "**/*.luau" }, globals = { mode = "deepest" } },
							},
						},
					},
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(customRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		-- src/a/legacy.luau matches all three levels
		assert.strContains(result.stdout, "error[customRule]: mode=deepest", 1)
		-- src/a/other.luau matches only the outermost override
		assert.strContains(result.stdout, "warning[customRule]: mode=a", 1)
		-- src/b/legacy.luau matches the nested paths but not the outermost override, so nothing applies
		assert.strContains(result.stdout, "warning[customRule]: mode=base", 1)
	end)

	suite:case("luteLintMergesOverrideRuleIgnoresWithBaseRuleIgnores", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		local legacyDir = path.join(sourceDir, "legacy")
		fs.createDirectory(testSubDir)
		fs.createDirectory(sourceDir)
		fs.createDirectory(legacyDir)

		local baseIgnoredFile = path.join(legacyDir, "baseIgnored.luau")
		local overrideIgnoredFile = path.join(legacyDir, "overrideIgnored.luau")
		local reportedFile = path.join(legacyDir, "reported.luau")
		fs.writeStringToFile(baseIgnoredFile, "print('base ignored')")
		fs.writeStringToFile(overrideIgnoredFile, "print('override ignored')")
		fs.writeStringToFile(reportedFile, "print('reported')")

		local customRulePath = path.join(testSubDir, "customRule.luau")
		fs.writeStringToFile(
			customRulePath,
			[[
local path = require("@std/path")

return {
	name = "customRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "customRule",
				severity = "warning",
				message = `custom rule ran on {path.basename(sourcepath)}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			ruleconfigs = {
				customRule = {
					ignores = { "**/baseIgnored.luau" },
				},
			},
			overrides = {
				{
					paths = { "**/legacy/**" },
					ruleconfigs = {
						customRule = {
							ignores = { "**/overrideIgnored.luau" },
						},
					},
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(customRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		assert.strNotContains(result.stdout, "baseIgnored.luau")
		assert.strNotContains(result.stdout, "overrideIgnored.luau")
		assert.strContains(result.stdout, "reported.luau")
		assert.strContains(result.stdout, "custom rule ran", 1)
	end)

	suite:case("luteLintAppliesOverrideIgnoresOnlyWithinMatchedOverride", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		local legacyDir = path.join(sourceDir, "legacy")
		local strictDir = path.join(sourceDir, "strict")
		fs.createDirectory(testSubDir)
		fs.createDirectory(sourceDir)
		fs.createDirectory(legacyDir)
		fs.createDirectory(strictDir)

		local legacyIgnoredFile = path.join(legacyDir, "legacyIgnored.luau")
		local legacyReportedFile = path.join(legacyDir, "legacyReported.luau")
		local strictIgnoredFile = path.join(strictDir, "strictIgnored.luau")
		fs.writeStringToFile(legacyIgnoredFile, "print('legacy ignored')")
		fs.writeStringToFile(legacyReportedFile, "print('legacy reported')")
		fs.writeStringToFile(strictIgnoredFile, "print('strict ignored')")

		local customRulePath = path.join(testSubDir, "customRule.luau")
		fs.writeStringToFile(
			customRulePath,
			[[
local path = require("@std/path")

return {
	name = "customRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "customRule",
				severity = "warning",
				message = `custom rule ran on {path.basename(sourcepath)}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			overrides = {
				{
					paths = { "**/legacy/**" },
					ignores = { "**/legacyIgnored.luau" },
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(customRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		assert.strNotContains(result.stdout, "custom rule ran on legacyIgnored.luau")
		assert.strContains(result.stdout, "custom rule ran on legacyReported.luau", 1)
		assert.strContains(result.stdout, "custom rule ran on strictIgnored.luau", 1)
	end)

	suite:case("luteLintAppliesOverrideRulePathsOnlyWithinMatchedOverride", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		local legacyDir = path.join(sourceDir, "legacy")
		local strictDir = path.join(sourceDir, "strict")
		fs.createDirectory(testSubDir)
		fs.createDirectory(sourceDir)
		fs.createDirectory(legacyDir)
		fs.createDirectory(strictDir)

		local legacyFile = path.join(legacyDir, "file.luau")
		local strictFile = path.join(strictDir, "file.luau")
		fs.writeStringToFile(legacyFile, "print('legacy')")
		fs.writeStringToFile(strictFile, "print('strict')")

		local baseRulePath = path.join(testSubDir, "baseRule.luau")
		fs.writeStringToFile(
			baseRulePath,
			[[
return {
	name = "baseRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "baseRule",
				severity = "warning",
				message = "base rule ran",
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local overrideRulePath = path.join(testSubDir, "overrideRule.luau")
		fs.writeStringToFile(
			overrideRulePath,
			[[
return {
	name = "overrideRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "overrideRule",
				severity = "warning",
				message = "override rule ran",
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			overrides = {
				{
					paths = { "**/legacy/**" },
					rulepaths = { "./overrideRule.luau" },
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(baseRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "base rule ran", 2)
		assert.strContains(result.stdout, "override rule ran", 1)
	end)

	suite:case("luteLintAppliesOverrideRuleConfigsToOverrideRulePaths", function(assert)
		local testSubDir = path.join(tmpDir, "module")
		local sourceDir = path.join(testSubDir, "src")
		local legacyDir = path.join(sourceDir, "legacy")
		local strictDir = path.join(sourceDir, "strict")
		fs.createDirectory(testSubDir)
		fs.createDirectory(sourceDir)
		fs.createDirectory(legacyDir)
		fs.createDirectory(strictDir)

		local legacyFile = path.join(legacyDir, "file.luau")
		local strictFile = path.join(strictDir, "file.luau")
		fs.writeStringToFile(legacyFile, "print('legacy')")
		fs.writeStringToFile(strictFile, "print('strict')")

		local baseRulePath = path.join(testSubDir, "baseRule.luau")
		fs.writeStringToFile(
			baseRulePath,
			[[
local path = require("@std/path")

return {
	name = "baseRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "baseRule",
				severity = "warning",
				message = `base rule flag={context.options.flag} file={path.basename(sourcepath)}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local overrideRulePath = path.join(testSubDir, "overrideRule.luau")
		fs.writeStringToFile(
			overrideRulePath,
			[[
return {
	name = "overrideRule",
	lint = function(cst, sourcepath, context)
		return {
			{
				lintname = "overrideRule",
				severity = "warning",
				message = `override rule flag={context.options.flag}`,
				location = cst.location,
				sourcepath = sourcepath,
			}
		}
	end
}
]]
		)

		local configFile = path.join(testSubDir, ".config.luau")
		fs.writeStringToFile(
			configFile,
			[[
return {
	lute = {
		lint = {
			overrides = {
				{
					paths = { "**/legacy/**" },
					rulepaths = { "./overrideRule.luau" },
					ruleconfigs = {
						overrideRule = {
							options = {
								flag = "configured",
							},
						},
						baseRule = {
							options = {
								flag = "configured",
							},
						},
					},
				},
			},
		}
	}
}
]]
		)

		local result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(baseRulePath),
			"-c",
			path.format(configFile),
			path.format(sourceDir),
		})

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "override rule flag=configured", 1)
		assert.strContains(result.stdout, "base rule flag=configured file=file.luau", 1)
		assert.strContains(result.stdout, "base rule flag=nil file=file.luau", 1)
	end)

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

	-- tests/cli/lint/fixtures/composition holds a preset, teamlints/recommended, whose rules noFoo and noBar both
	-- fire on src/sample.luau. noFoo reports globals.team.mode; noBar reports options.label and ships off.
	const compositionFixture = path.join(process.cwd(), "tests", "cli", "lint", "fixtures", "composition")

	-- Lints src by default; nested holds a/legacy.luau, a/other.luau and b/other.luau, which each use bar
	const function lintComposition(configName: string?, directory: string?): process.ProcessResult
		const args = { lutePath, "lint", "--no-default-lints" }
		if configName then
			tableext.extend(args, { "-c", path.format(path.join(compositionFixture, configName)) })
		end
		table.insert(args, path.format(path.join(compositionFixture, directory or "src")))
		return runProcess(args, path.format(compositionFixture))
	end

	suite:case("composedDedicatedConfigExtendsRequiredPreset", function(assert)
		const result = lintComposition("required-preset.config.luau")

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "error[noFoo]: no foo mode=project", 1)
		assert.strContains(result.stdout, "warning[noBar]: no bar label=preset", 1)
	end)

	suite:case("composedSharedConfigExtendsAliasPath", function(assert)
		const result = lintComposition()

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "error[noFoo]: no foo mode=base", 1)
		assert.strNotContains(result.stdout, "noBar")
	end)

	suite:case("composedSharedConfigWithoutLuteKeyIsNotALintConfig", function(assert)
		const result = runProcess({
			lutePath,
			"lint",
			"--no-default-lints",
			"-r",
			path.format(path.join(compositionFixture, "teamlints", "rules", "noBar.luau")),
			path.format(path.join(compositionFixture, "src")),
		}, path.format(path.join(compositionFixture, "without-lute-key")))

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "warning[noBar]: no bar label=nil", 1)
	end)

	suite:case("composedOverrideCanExtend", function(assert)
		const result = lintComposition("override-extends.config.luau")

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "error[noFoo]: no foo mode=base", 1)
	end)

	suite:case("composedOverrideTurnsPresetRuleBackOn", function(assert)
		const result = lintComposition("override-reenables.config.luau", "nested")

		assert.eq(result.exitcode, 1)
		-- only a/other.luau: b is outside the override, and a/legacy.luau turns it off again
		assert.strContains(result.stdout, "warning[noBar]: no bar label=preset", 1)
		assert.strContains(result.stdout, "other.luau", 1)
		assert.strNotContains(result.stdout, "legacy.luau")
	end)

	suite:case("composedPresetInOverrideKeepsRulesOff", function(assert)
		const result = lintComposition("override-preset-keeps-off.config.luau", "nested")

		assert.eq(result.exitcode, 0)
		assert.strNotContains(result.stdout, "noBar")
	end)

	suite:case("composedConfigErrorExitsWithLintFailed", function(assert)
		const result = lintComposition("cycle.config.luau")

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "cycle.config.luau > ./cycle.config: config extends itself")
	end)

	suite:case("configWithNonTableLuteKeyErrors", function(assert)
		const result = lintComposition("lute-not-table.config.luau")

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "lute must be a table")
	end)

	suite:case("configThatFailsToLoadIsReported", function(assert)
		const result = lintComposition("fails-to-load.config.luau")

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "Error loading lint config")
		assert.strContains(result.stderr, "boom")
	end)

	-- Source for a rule named `name` that reports every file it lints with `message`
	const function reportingRule(name: string, message: string): string
		return string.format(
			[[return {
	name = %q,
	lint = function(cst, sourcepath)
		return { { lintname = %q, severity = "warning", message = %q, location = cst.location, sourcepath = sourcepath } }
	end,
}]],
			name,
			name,
			message
		)
	end

	-- Writes `files` under tmpDir/module, then lints its src directory with its .config.luau
	const function lintProject(files: { [string]: string }, extraArgs: { string }?): process.ProcessResult
		const root = path.join(tmpDir, "module")
		for relativePath, contents in files do
			const filePath = path.join(root, relativePath)
			fs.createDirectory(path.dirname(filePath), { makeParents = true })
			fs.writeStringToFile(filePath, contents)
		end
		const args = { lutePath, "lint", "-c", path.format(path.join(root, ".config.luau")) }
		tableext.extend(args, extraArgs or {})
		table.insert(args, path.format(path.join(root, "src")))
		return runProcess(args, path.format(root))
	end

	suite:case("customRuleReplacesBundledRuleAndKeepsItsSettings", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = {
	rulepaths = { "./rules" },
	ruleconfigs = { divide_by_zero = { severity = "error" } },
} } }]],
			["rules/divide_by_zero.luau"] = reportingRule("divide_by_zero", "custom divide"),
			["src/a.luau"] = "print(1 / 0)",
		})

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "error[divide_by_zero]: custom divide", 1)
		assert.strNotContains(result.stdout, LINT_RULE_MESSAGES.divide_by_zero)
		assert.strContains(
			result.stderr,
			"divide_by_zero.luau (rulepaths in .config.luau) replaces the bundled rule\n",
			1
		)
	end)

	suite:case("overrideReplacingBundledRuleKeepsItsSettings", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = {
	ruleconfigs = { divide_by_zero = { severity = "error" } },
	overrides = { { paths = { "**/legacy/**" }, rulepaths = { "./override-rules" } } },
} } }]],
			["override-rules/divide_by_zero.luau"] = reportingRule("divide_by_zero", "custom divide"),
			["src/a.luau"] = "print(1 / 0)",
			["src/legacy/b.luau"] = "print(1 / 0)",
		})

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "error[divide_by_zero]: Dividing by zero", 1)
		assert.strContains(result.stdout, "error[divide_by_zero]: custom divide", 1)
		assert.strContains(
			result.stderr,
			"(rulepaths in .config.luau > overrides[1]) replaces the bundled rule in the files it applies to",
			1
		)
	end)

	suite:case("customRulesWithTheSameNameAcrossLayersError", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = { extends = { "./preset" }, rulepaths = { "./rules" } } } }]],
			["preset.luau"] = [[return { rulepaths = { "./preset-rules" } }]],
			["preset-rules/myRule.luau"] = reportingRule("myRule", "from preset"),
			["rules/myRule.luau"] = reportingRule("myRule", "from project"),
			["src/a.luau"] = "print(1)",
		}, { "--no-default-lints" })

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "rule 'myRule' is defined by both ", 1)
		assert.strContains(result.stderr, "preset-rules/myRule.luau (rulepaths in .config.luau > ./preset) and ", 1)
		assert.strContains(result.stderr, "rules/myRule.luau (rulepaths in .config.luau)\n", 1)
	end)

	suite:case("customRulesWithTheSameNameInOneFolderError", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = { rulepaths = { "./rules" } } } }]],
			["rules/b.luau"] = reportingRule("myRule", "from b"),
			["rules/a.luau"] = reportingRule("myRule", "from a"),
			["src/a.luau"] = "print(1)",
		}, { "--no-default-lints" })

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "a.luau (rulepaths in .config.luau) and ", 1)
		assert.strContains(result.stderr, "b.luau (rulepaths in .config.luau)\n", 1)
	end)

	suite:case("overrideRuleWithTheSameNameAsTopLevelRuleErrors", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = {
	rulepaths = { "./rules" },
	overrides = { { paths = { "**/legacy/**" }, rulepaths = { "./override-rules" } } },
} } }]],
			["rules/myRule.luau"] = reportingRule("myRule", "from project"),
			["override-rules/myRule.luau"] = reportingRule("myRule", "from override"),
			["src/a.luau"] = "print(1)",
		}, { "--no-default-lints" })

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "rules/myRule.luau (rulepaths in .config.luau) and ", 1)
		assert.strContains(result.stderr, "override-rules/myRule.luau (rulepaths in .config.luau > overrides[1])", 1)
	end)

	suite:case("siblingOverrideRulesWithTheSameNameError", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = {
	overrides = {
		{ paths = { "**/legacy/**" }, rulepaths = { "./legacy-rules" } },
		{ paths = { "**/core/**" }, rulepaths = { "./core-rules" } },
	},
} } }]],
			["legacy-rules/myRule.luau"] = reportingRule("myRule", "from legacy"),
			["core-rules/myRule.luau"] = reportingRule("myRule", "from core"),
			["src/a.luau"] = "print(1)",
		}, { "--no-default-lints" })

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "legacy-rules/myRule.luau (rulepaths in .config.luau > overrides[1]) and ", 1)
		assert.strContains(result.stderr, "core-rules/myRule.luau (rulepaths in .config.luau > overrides[2])", 1)
	end)

	suite:case("rulesFlagTakesPrecedenceOverConfigAndOverrides", function(assert)
		const root = path.join(tmpDir, "module")
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = {
	rulepaths = { "./rules" },
	ruleconfigs = { myRule = { severity = "error" } },
	overrides = { { paths = { "**/legacy/**" }, rulepaths = { "./override-rules" } } },
} } }]],
			["rules/myRule.luau"] = reportingRule("myRule", "from project"),
			["override-rules/myRule.luau"] = reportingRule("myRule", "from override"),
			["cli-rules/myRule.luau"] = reportingRule("myRule", "from cli"),
			["src/a.luau"] = "print(1)",
			["src/legacy/b.luau"] = "print(2)",
		}, { "--no-default-lints", "-r", path.format(path.join(root, "cli-rules", "myRule.luau")) })

		assert.eq(result.exitcode, 1)
		-- the config's settings were for the rule --rules replaced
		assert.strContains(result.stdout, "warning[myRule]: from cli", 2)
		assert.strNotContains(result.stdout, "from project")
		assert.strNotContains(result.stdout, "from override")
		assert.strContains(result.stderr, "myRule.luau (--rules) replaces the one from ", 2)
	end)

	suite:case("ruleFileReachedTwiceIsOneRule", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = { extends = { "./preset" }, rulepaths = { "./rules" } } } }]],
			["preset.luau"] = [[return { rulepaths = { "./rules/myRule.luau" } }]],
			["rules/myRule.luau"] = reportingRule("myRule", "from project"),
			["src/a.luau"] = "print(1)",
		}, { "--no-default-lints" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "warning[myRule]: from project", 1)
		assert.eq(result.stderr, "")
	end)

	suite:case("ruleReplacementWarningsKeepJsonOutputValid", function(assert)
		const result = lintProject({
			[".config.luau"] = [[return { lute = { lint = { rulepaths = { "./rules" } } } }]],
			["rules/divide_by_zero.luau"] = reportingRule("divide_by_zero", "custom divide"),
			["src/a.luau"] = "print(1 / 0)",
		}, { "-j" })

		assert.eq(result.exitcode, 0)
		assert.never.throws(function()
			json.deserialize(result.stdout)
		end)
		assert.strContains(result.stderr, "replaces the bundled rule", 1)
	end)

	suite:case("emptyLoopWhile", function(assert)
		lintTestHelper(assert, {
			content = [[
while condition do
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-2:4 ──
   │
 1 │ ╭ while condition do
 2 │ │ end
   │ ╰──────────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopRepeat", function(assert)
		lintTestHelper(assert, {
			content = [[
repeat
until condition
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-2:16 ──
   │
 1 │ ╭ repeat
 2 │ │ until condition
   │ ╰───────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopNumericFor", function(assert)
		lintTestHelper(assert, {
			content = [[
for i = 1, 10 do
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-2:4 ──
   │
 1 │ ╭ for i = 1, 10 do
 2 │ │ end
   │ ╰────────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopGenericFor", function(assert)
		lintTestHelper(assert, {
			content = [[
for _, value in items do
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-2:4 ──
   │
 1 │ ╭ for _, value in items do
 2 │ │ end
   │ ╰────────────────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopOneLineWhile", function(assert)
		lintTestHelper(assert, {
			content = [[
while true do end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:1-18 ──
   │
 1 │ while true do end
   │ ^^^^^^^^^^^^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopWithBody", function(assert)
		lintTestHelper(assert, {
			content = [[
while true do
	print(1)
end
repeat
	print(1)
until true
for i = 1, 10 do
	print(i)
end
for _, value in items do
	print(value)
end
for i = 1, 10 do
	do
	end
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 0 },
			},
		})
	end)

	suite:case("emptyLoopInsideFunctionDoAndIf", function(assert)
		lintTestHelper(assert, {
			content = [[
local function f()
	while true do
	end
end
do
	for i = 1, 3 do
	end
end
if true then
	for _, value in items do
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 3 },
				{
					expectedOutput = [[
violator.luau:2:2-3:5 ──
   │
 2 │ ╭     while true do
 3 │ │     end
   │ ╰─────────────────^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:6:2-7:5 ──
   │
 6 │ ╭     for i = 1, 3 do
 7 │ │     end
   │ ╰───────────────────^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:10:2-11:5 ──
    │
 10 │ ╭     for _, value in items do
 11 │ │     end
    │ ╰────────────────────────────^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopNestedOnlyInner", function(assert)
		lintTestHelper(assert, {
			content = [[
while true do
	while false do
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:2:2-3:5 ──
   │
 2 │ ╭     while false do
 3 │ │     end
   │ ╰──────────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopCommentsCountFalse", function(assert)
		lintTestHelper(assert, {
			content = [=[
while condition do
	-- TODO
end

repeat
	--[[ still a comment ]]
until false
]=],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 2 },
				{
					expectedOutput = [[
violator.luau:1:1-3:4 ──
   │
 1 │ ╭ while condition do
 2 │ │     -- TODO
 3 │ │ end
   │ ╰──────────────────^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [=[
violator.luau:5:1-7:12 ──
   │
 5 │ ╭ repeat
 6 │ │     --[[ still a comment ]]
 7 │ │ until false
   │ ╰───────────────────────────^
   │
]=],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopCommentsCountTrue", function(assert)
		local configContents = [[
return {
	lute = { lint = { ruleconfigs = {
		empty_loop = {
			options = {
				comments_count = true,
			},
		},
	} } },
}
]]
		lintTestHelper(assert, {
			content = [=[
while condition do
	-- TODO
end

repeat
	--[[ still a comment ]]
until false

for i = 1, 10 do
end

for _, value in items do
	-- kept
end
]=],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			configContents = configContents,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:9:1-10:4 ──
    │
 9  │ ╭ for i = 1, 10 do
 10 │ │ end
    │ ╰────────────────^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopWaitOnCall", function(assert)
		lintTestHelper(assert, {
			content = [[
local start = os.clock()
while os.clock() - start < 0.2 do
end
while true do
end
repeat
until os.clock() - start >= 0.2
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:4:1-5:4 ──
   │
 4 │ ╭ while true do
 5 │ │ end
   │ ╰─────────────^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("emptyLoopSeleneCases", function(assert)
		lintTestHelper(assert, {
			content = [=[
for _ = 1, 10 do
    return "Should not warn"
end

for _ = 1, 10 do
    print("Should not warn")
end

for _ = 1, 10 do
    -- Should warn
end

for _ = 1, 10 do
    --[[
    Should warn
    ]]
end

for _ = 1, 10 do


    
end

for _ in pairs({}) do
    return "Should not warn"
end

for _ in pairs({}) do
end

for _ in ipairs({}) do
    return "Should not warn"
end

for _ in ipairs({}) do
end

for _ in {} do
    return "Should not warn"
end

for _ in {} do
end

for _ in a() do
    return "Should not warn"
end

for _ in a() do
end

while true do
    return "Should not warn"
end

while true do
end

repeat
    return "Should not warn"
until true

repeat
until true
-- comment here shouldn't break anything
]=],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 9 },
				{ expectedOutput = "violator.luau:9:1-", count = 1 },
				{ expectedOutput = "violator.luau:13:1-", count = 1 },
				{ expectedOutput = "violator.luau:19:1-", count = 1 },
				{ expectedOutput = "violator.luau:29:1-", count = 1 },
				{ expectedOutput = "violator.luau:36:1-", count = 1 },
				{ expectedOutput = "violator.luau:43:1-", count = 1 },
				{ expectedOutput = "violator.luau:50:1-", count = 1 },
				{ expectedOutput = "violator.luau:57:1-", count = 1 },
				{ expectedOutput = "violator.luau:64:1-", count = 1 },
			},
		})
	end)

	suite:case("emptyLoopSeleneCasesCommentsCount", function(assert)
		local configContents = [[
return {
	lute = { lint = { ruleconfigs = {
		empty_loop = {
			options = {
				comments_count = true,
			},
		},
	} } },
}
]]
		lintTestHelper(assert, {
			content = [=[
for _ = 1, 10 do
    return "Should not warn"
end

for _ = 1, 10 do
    print("Should not warn")
end

for _ = 1, 10 do
    -- Should not warn
end

for _ = 1, 10 do
    --[[
    Should not warn
    ]]
end

for _ = 1, 10 do



end

for _ in pairs({}) do
    return "Should not warn"
end

for _ in pairs({}) do
end

for _ in ipairs({}) do
    return "Should not warn"
end

for _ in ipairs({}) do
end

for _ in {} do
    return "Should not warn"
end

for _ in {} do
end

for _ in a() do
    return "Should not warn"
end

for _ in a() do
end

while true do
    return "Should not warn"
end

while true do
end

repeat
    return "Should not warn"
until true

repeat
until true
-- comment here shouldn't break anything
]=],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.empty_loop,
			disableDefaultLints = true,
			configContents = configContents,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.empty_loop, count = 7 },
				{ expectedOutput = "violator.luau:19:1-", count = 1 },
				{ expectedOutput = "violator.luau:29:1-", count = 1 },
				{ expectedOutput = "violator.luau:36:1-", count = 1 },
				{ expectedOutput = "violator.luau:43:1-", count = 1 },
				{ expectedOutput = "violator.luau:50:1-", count = 1 },
				{ expectedOutput = "violator.luau:57:1-", count = 1 },
				{ expectedOutput = "violator.luau:64:1-", count = 1 },
			},
		})
	end)

	suite:case("preferConstLocal", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1
print(x)
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 1 },
				{ expectedOutput = "violator.luau:1:1-6", count = 1 },
			},
		})
	end)

	suite:case("preferConstLocalFunction", function(assert)
		lintTestHelper(assert, {
			content = [[
local function f(n)
	if n <= 0 then
		return 0
	end
	return f(n - 1)
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 1 },
				{ expectedOutput = "violator.luau:1:1-6", count = 1 },
			},
		})
	end)

	suite:case("preferConstNestedAndParameterWrite", function(assert)
		lintTestHelper(assert, {
			content = [[
local function outer(param)
	param = 1
	local function inner()
		return param
	end
	do
		local value = inner()
		return value
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 3 },
				{ expectedOutput = "violator.luau:1:1-6", count = 1 },
				{ expectedOutput = "violator.luau:3:2-7", count = 1 },
				{ expectedOutput = "violator.luau:7:3-8", count = 1 },
			},
		})
	end)

	suite:case("suspiciousReverseLoop", function(assert)
		lintTestHelper(assert, {
			content = [[
for i = #items, 1 do
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.suspicious_reverse_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.suspicious_reverse_loop, count = 1 },
				{
					expectedOutput = [[
violator.luau:1:9-18 ──
   │
 1 │ for i = #items, 1 do
   │         ^^^^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("preferConstTableMutation", function(assert)
		lintTestHelper(assert, {
			content = [[
local items = { count = 0 }
items[1] = "first"
items.named = true
items.count += 1
function items.method()
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 1 },
				{ expectedOutput = "violator.luau:1:1-6", count = 1 },
			},
		})
	end)

	suite:case("preferConstIfLocal", function(assert)
		lintTestHelper(assert, {
			content = [[
if local count = #items then
	print(count)
elseif local extra = other then
	print(extra)
end
local value = if local found = items[1] then found else 0
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 4 },
				{ expectedOutput = "violator.luau:1:4-9", count = 1 },
				{ expectedOutput = "violator.luau:3:8-13", count = 1 },
				{ expectedOutput = "violator.luau:6:1-6", count = 1 },
				{ expectedOutput = "violator.luau:6:18-23", count = 1 },
			},
		})
	end)

	suite:case("suspiciousReverseLoopOneAndZero", function(assert)
		lintTestHelper(assert, {
			content = [[
for _ = #x, 1 do
end

for _ = #x, 0 do
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.suspicious_reverse_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.suspicious_reverse_loop, count = 2 },
				{ expectedOutput = "violator.luau:1:9-14", count = 1 },
				{ expectedOutput = "violator.luau:4:9-14", count = 1 },
			},
		})
	end)

	suite:case("preferConstSkipsAssignments", function(assert)
		lintTestHelper(assert, {
			content = [[
local x = 1
x = 2
local y = 1
y += 1
local function f()
end
f = nil
local function g()
end
function g()
end
local z
z = 1
local w
local a, b = 1, 2
b = 3
const c = 1
const function h()
end
export function already()
end
function global()
end
for i = 1, 3 do
end
for _, value in items do
end
local kept = 1
local function writesKept()
	kept = 2
end
do
	local shadow = 1
	shadow = 2
end
if local rebound = 1 then
	rebound = 2
end
local counter = 0
local function bumps()
	counter += 1
end
if condition then
	counter += 1
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 2 },
				{ expectedOutput = "violator.luau:29:1-6", count = 1 },
				{ expectedOutput = "violator.luau:40:1-6", count = 1 },
			},
		})
	end)

	suite:case("preferConstSkipsNonFirstAssignmentTarget", function(assert)
		lintTestHelper(assert, {
			content = [[
local kept = 1
other, kept = 2, 3

local cb = nil
cb = function() end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.prefer_const, count = 0 },
			},
		})
	end)

	suite:case("suspiciousReverseLoopIgnored", function(assert)
		lintTestHelper(assert, {
			content = [[
for i = #x, 1, -1 do
end
for i = #x, 1, y do
end
for i = #x, 2 do
end
for i = n, 1 do
end
for i = #x - 1, 1 do
end
for i = #x, -1 do
end
for _, value in items do
end
local function f()
	for i = #x, 1, -1 do
	end
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.suspicious_reverse_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.suspicious_reverse_loop, count = 0 },
			},
		})
	end)

	suite:case("preferConstAutoFix", function(assert)
		lintTestHelper(assert, {
			content = [[
local a = 1 local b = 2
local function f()
	return a
end
export local x = 1 -- keep
@native
local function g()
	return 1
end
if local y = 1 then
	print(y)
end
local n: number = 5
local p, q = 1, 2
local const = 42
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.prefer_const,
			disableDefaultLints = true,
			expectedAutofixContents = [[
const a = 1 const b = 2
const function f()
	return a
end
export const x = 1 -- keep
@native
const function g()
	return 1
end
if const y = 1 then
	print(y)
end
const n: number = 5
const p, q = 1, 2
const const = 42
]],
		})
	end)

	suite:case("suspiciousReverseLoopParenthesesCastAndFraction", function(assert)
		lintTestHelper(assert, {
			content = [[
for i = (#items), (1) do
end
for i = #items :: number, 1.0 do
end
local function f()
	do
		for i = #items, 0 do
		end
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.suspicious_reverse_loop,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.suspicious_reverse_loop, count = 3 },
				{ expectedOutput = "violator.luau:1:9-22", count = 1 },
				{ expectedOutput = "violator.luau:3:9-30", count = 1 },
				{ expectedOutput = "violator.luau:7:11-20", count = 1 },
			},
		})
	end)

	suite:case("ifsSameCondRepeatedElseIf", function(assert)
		lintTestHelper(assert, {
			content = [[
if x == 1 then
elseif x == 1 then
end

if x == 1 then
elseif y == 1 then
elseif y == 1 then
end

if foo() then
elseif foo() then
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.ifs_same_cond,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.ifs_same_cond, count = 2 },
				{
					expectedOutput = [[
violator.luau:2:8-14 ──
   │
 2 │ elseif x == 1 then
   │        ^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:7:8-14 ──
   │
 7 │ elseif y == 1 then
   │        ^^^^^^
   │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("ifsSameCondFormattingBindingAndNesting", function(assert)
		lintTestHelper(assert, {
			content = [=[
if x==1 then
elseif x  ==  1 --[[c]] then
end

if a then
elseif b then
elseif a then
elseif b then
end

if local v = b then
elseif b then
end

local function nested()
	if p then
	else
		if q then
		elseif q then
		end
	end
end
]=],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.ifs_same_cond,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.ifs_same_cond, count = 5 },
				{
					expectedOutput = [=[
violator.luau:2:8-16 ──
   │
 2 │ elseif x  ==  1 --[[c]] then
   │        ^^^^^^^^
   │
]=],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:7:8-9 ──
   │
 7 │ elseif a then
   │        ^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:8:8-9 ──
   │
 8 │ elseif b then
   │        ^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:12:8-9 ──
    │
 12 │ elseif b then
    │        ^
    │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:19:10-11 ──
    │
 19 │         elseif q then
    │                ^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("ifsSameCondIfExpressions", function(assert)
		lintTestHelper(assert, {
			content = [[
local a = if x == 1 then "a" elseif x == 1 then "b" else "c"

local b = if p then 1
	elseif q then 2
	elseif p then 3
	else 4

local function f()
	return if next() then 1 elseif next() then 2 else 3
end

local c = if x then if y then 1 elseif y then 2 else 3 else 4

local d = if local v = x then v elseif local w = x then w else 0
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.ifs_same_cond,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.ifs_same_cond, count = 4 },
				{
					expectedOutput = [[
 1 │ local a = if x == 1 then "a" elseif x == 1 then "b" else "c"
   │                                     ^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
 5 │     elseif p then 3
   │            ^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
 12 │ local c = if x then if y then 1 elseif y then 2 else 3 else 4
    │                                        ^
    │
]],
					count = 1,
				},
				{
					expectedOutput = [[
 14 │ local d = if local v = x then v elseif local w = x then w else 0
    │                                                  ^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("ifsSameCondIgnored", function(assert)
		lintTestHelper(assert, {
			content = [[
if x == 1 then
elseif x == 2 then
elseif y == 1 then
elseif not x then
elseif x.a then
elseif x.b then
elseif x[1] then
elseif x[2] then
end

if f(x) then
elseif f(x) then
elseif t[g()] then
elseif t[g()] then
elseif { g() } then
elseif { g() } then
elseif function() return g() end then
elseif function() return g() end then
end

if s == 'a' then
elseif s == "a" then
elseif n == 1 then
elseif n == 1.0 then
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.ifs_same_cond,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.ifs_same_cond, count = 0 },
			},
		})
	end)

	suite:case("ifSameThenElseRepeatedBody", function(assert)
		lintTestHelper(assert, {
			content = [[
if 1 then
    print(1)
elseif 2 then
    print(1)
else
    print(1)
end

if 1 then
    print(1)
elseif 2 then
    print(2)
elseif 3 then
    print(2)
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.if_same_then_else,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.if_same_then_else, count = 3 },
				{
					expectedOutput = [[
violator.luau:4:5-13 ──
   │
 4 │     print(1)
   │     ^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:6:5-13 ──
   │
 6 │     print(1)
   │     ^^^^^^^^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:14:5-13 ──
    │
 14 │     print(2)
    │     ^^^^^^^^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("ifSameThenElseIfLocal", function(assert)
		lintTestHelper(assert, {
			content = [[
if local admin = getAdmin() then
	print(admin)
elseif local admin = getModerator() then
	print(admin)
end

if local admin = getAdmin() then
	print(admin)
elseif foo then
	print(admin)
end

if foo then
	print(admin)
elseif local admin = getAdmin() then
	print(admin)
elseif bar then
	print(admin)
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.if_same_then_else,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.if_same_then_else, count = 1 },
				{
					expectedOutput = [[
violator.luau:18:2-14 ──
    │
 18 │     print(admin)
    │     ^^^^^^^^^^^^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("ifSameThenElseFormattingElseAndNesting", function(assert)
		lintTestHelper(assert, {
			content = [[
if a then
	local n = 1
	print(n)
elseif b then
	local n   = 1 -- note
	print( n )
else
	return
end

if a then
	return 1
else
	return 1
end

local function f()
	if a then
		run(function(v) return v end)
	elseif b then
		run(function(v) return v end)
	end
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.if_same_then_else,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.if_same_then_else, count = 3 },
				{
					expectedOutput = [[
violator.luau:5:2-6:12 ──
   │
 5 │ ╭     local n   = 1 -- note
 6 │ │     print( n )
   │ ╰─────────────────────────^
   │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:14:2-10 ──
    │
 14 │     return 1
    │     ^^^^^^^^
    │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:21:3-32 ──
    │
 21 │         run(function(v) return v end)
    │         ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
    │
]],
					count = 1,
				},
			},
		})
	end)

	suite:case("ifSameThenElseIgnored", function(assert)
		lintTestHelper(assert, {
			content = [[
if a then
	print(1)
elseif b then
	print(2)
elseif c then
	print(1, 2)
else
	return
end

if a then
elseif b then
else
end

if a then
	print("a")
elseif b then
	print('a')
end
]],
			expectedExitCode = 0,
			rulePath = defaultRulesPaths.if_same_then_else,
			disableDefaultLints = true,
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.if_same_then_else, count = 0 },
			},
		})
	end)

	suite:case("ifSameThenElseCommentsCount", function(assert)
		lintTestHelper(assert, {
			content = [[
if a then
	local n = 1
	print(n)
elseif b then
	local n = 1 -- note
	print(n)
end

if a then
	-- keep
	return 1
elseif b then
	return 1
end

if a then
	print(n)
elseif b then
	print( n )
end

if a then
	return 1 -- same
else
	return 1 -- same
end
]],
			expectedExitCode = 1,
			rulePath = defaultRulesPaths.if_same_then_else,
			disableDefaultLints = true,
			configContents = [[
return {
	lute = {
		lint = {
			ruleconfigs = {
				if_same_then_else = {
					options = {
						comments_count = true,
					},
				},
			},
		},
	},
}
]],
			outputExpectations = {
				{ expectedOutput = LINT_RULE_MESSAGES.if_same_then_else, count = 2 },
				{
					expectedOutput = [[
violator.luau:19:2-12 ──
    │
 19 │     print( n )
    │     ^^^^^^^^^^
    │
]],
					count = 1,
				},
				{
					expectedOutput = [[
violator.luau:25:2-10 ──
    │
 25 │     return 1 -- same
    │     ^^^^^^^^
    │
]],
					count = 1,
				},
			},
		})
	end)
end)

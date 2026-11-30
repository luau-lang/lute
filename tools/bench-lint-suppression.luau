-- Benchmark `lute lint`'s handling of suppression comments (lute-lint-ignore, lute-lint-report and
-- lute-lint-global-ignore), which runs once per violation. Run from the repo root:
--   lute tools/bench-lint-suppression.luau

local fs = require("@std/fs")
local internalTypes = require("../lute/cli/commands/lint/internaltypes")
local lintCore = require("../lute/cli/commands/lint/lintCore")

-- lute lint's default rules.
local rules = {
	require("../lute/cli/commands/lint/rules/almost_swapped"),
	require("../lute/cli/commands/lint/rules/constant_table_comparison"),
	require("../lute/cli/commands/lint/rules/divide_by_zero"),
	require("../lute/cli/commands/lint/rules/duplicate_keys"),
	require("../lute/cli/commands/lint/rules/empty_if_block"),
	require("../lute/cli/commands/lint/rules/global_function_in_scope"),
	require("../lute/cli/commands/lint/rules/parenthesized_conditions"),
	require("../lute/cli/commands/lint/rules/unused_variable"),
}
local RUNS = 5

local configData: internalTypes.RuleConfigData = { ruleConfigs = {}, ruleIgnores = {}, globals = {} }
for _, rule in rules do
	configData.ruleConfigs[rule.name] = {}
end

-- `count` top-level statements; every `every`th one divides by zero, and every `directiveEvery`th
-- violation (if set) has a lute-lint-ignore comment above it.
local function generated(count: number, every: number, directiveEvery: number?): string
	local lines = {}
	local violations = 0
	for index = 1, count do
		if index % every == 0 then
			violations += 1
			if directiveEvery and violations % directiveEvery == 0 then
				table.insert(lines, "-- lute-lint-ignore(divide_by_zero)")
			end
			table.insert(lines, `print({index} / 0)`)
		else
			table.insert(lines, `print({index})`)
		end
	end
	return table.concat(lines, "\n")
end

local function collectLuau(dir: string, results: { string })
	for _, entry in fs.listDirectory(dir) do
		local fullPath = `{dir}/{entry.name}`
		if entry.type == "dir" and entry.name ~= "extern" then
			collectLuau(fullPath, results)
		elseif entry.type == "file" and string.match(entry.name, "%.luau$") then
			table.insert(results, fs.readFileToString(fullPath))
		end
	end
end

local repoFiles = {}
collectLuau("lute", repoFiles)

local cases: { { name: string, sources: { string } } } = {
	{ name = `this repo's lute/ ({#repoFiles} files)`, sources = repoFiles },
	{ name = "1,000 lines, 10 violations", sources = { generated(1000, 100) } },
	{ name = "3,000 lines, 300 violations", sources = { generated(3000, 10) } },
	{ name = "3,000 lines, 300 violations, 30 ignored", sources = { generated(3000, 10, 10) } },
	{ name = "3,000 lines, 3,000 violations", sources = { generated(3000, 1) } },
}

for _, case in cases do
	local timings = {}
	local violations = 0
	for _ = 1, RUNS do
		violations = 0
		local start = os.clock()
		for _, source in case.sources do
			violations += #lintCore.lintString(source, rules, nil, configData, false)
		end
		table.insert(timings, os.clock() - start)
	end
	table.sort(timings)
	print(
		string.format("%-45s %6d violations  median %8.1f ms", case.name, violations, timings[(RUNS + 1) // 2] * 1000)
	)
end

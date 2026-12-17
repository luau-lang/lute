local fs = require("@std/fs")
local json = require("@std/json")
local parser = require("@std/syntax/parser")
local path = require("@std/path")
local process = require("@std/process")
local strext = require("@std/stringext")
local system = require("@std/system")
local test = require("@std/test")

local docsDir = "docs/cli/lint"
local rulesDir = path.join(process.cwd(), "lute", "cli", "commands", "lint", "rules")
local lutePath = path.format(process.execPath())
local tmpDir = path.join(system.tmpdir(), `lute-lint-doc-examples-{process.pid()}`)

-- Each `luau` block under "## Example violations" runs through the page's rule, the way a reader would paste it. The
-- sentence before a block says what to expect. A block shown as code to write instead, or as not reported, must report
-- nothing. A block the rule warns on must report something, and every top-level statement in it except plain
-- assignments and calls, which a page uses to show how a value is used.
type Block = { lead: string, code: string, line: number }

local CONTEXT_STATEMENTS = { assign = true, compoundassign = true, expression = true }

local function pageBlocks(source: string): ({ Block }, { Block })
	local lines = source:split("\n")
	local examples, configs = {}, {}
	local section, lead = "", ""
	local i = 1
	while i <= #lines do
		local line = lines[i]
		if strext.hasPrefix(line, "## ") then
			section = line:sub(4)
		elseif strext.hasPrefix(line, "```") then
			local first = i
			i += 1
			while i <= #lines and not strext.hasPrefix(lines[i], "```") do
				i += 1
			end
			if line == "```luau" then
				local block = { lead = lead, code = table.concat(lines, "\n", first + 1, i - 1) .. "\n", line = first }
				if strext.hasPrefix(block.code, "return {") then
					table.insert(configs, block)
				elseif section == "Example violations" then
					table.insert(examples, block)
				end
			end
		elseif strext.trim(line) ~= "" then
			lead = line
		end
		i += 1
	end
	return examples, configs
end

local function expectsReports(lead: string): boolean?
	local lower = lead:lower()
	if lower:find("instead") or lower:find("not reported") or lower:find("silence") then
		return false
	elseif lower:find("warn") or lower:find("report") then
		return true
	end
	return nil
end

local function run(args: { string }): process.ProcessResult
	return process.run(args, { cwd = path.format(tmpDir) })
end

type Range = { first: number, last: number }

local function field(value: json.Value, key: string): json.Value
	return assert(json.asObject(value), `expected a JSON object with '{key}'`)[key]
end

local function entries(value: json.Value): json.Array
	return assert(json.asArray(value), "expected a JSON array")
end

-- `--json` counts lines from 0, and the parser's locations count from 1.
local function lineOf(position: json.Value): number
	local line = field(position, "line")
	assert(type(line) == "number", "expected a line number")
	return line + 1
end

local function reportedRanges(rule: string, file: string): ({ Range }?, string)
	local result = run({
		lutePath,
		"lint",
		"--no-default-lints",
		"-r",
		path.format(path.join(rulesDir, `{rule}.luau`)),
		"--json",
		file,
	})
	if result.exitcode ~= 0 or not strext.hasPrefix(result.stdout, "{") then
		return nil, result.stdout .. result.stderr
	end
	local ranges = {}
	for _, fileItem in entries(field(json.deserialize(result.stdout), "items")) do
		for _, violation in entries(field(fileItem, "items")) do
			local range = field(violation, "range")
			table.insert(ranges, { first = lineOf(field(range, "start")), last = lineOf(field(range, "end")) })
		end
	end
	return ranges, ""
end

local function rulePages(): { string }
	local names = {}
	for _, entry in fs.listDirectory(docsDir) do
		if entry.type == "file" and strext.hasSuffix(entry.name, ".md") and entry.name ~= "index.md" then
			table.insert(names, entry.name:sub(1, -4))
		end
	end
	table.sort(names)
	return names
end

test.suite("lint rule doc examples", function(suite)
	suite:beforeAll(function()
		fs.createDirectory(path.format(tmpDir), { makeParents = true })
	end)

	suite:afterAll(function()
		fs.removeDirectory(path.format(tmpDir), { recursive = true })
	end)

	for _, rule in rulePages() do
		local page = `{docsDir}/{rule}.md`
		local examples, configs = pageBlocks(fs.readFileToString(page))

		suite:case(`{rule}: examples do what the page says`, function(assert)
			assert.eq(#examples > 0, true, `{page} has no luau examples under "## Example violations"`)
			for _, block in examples do
				local at = `{page}:{block.line}`
				local expected = expectsReports(block.lead)
				assert.neq(expected, nil, `{at}: the sentence before this block must say whether it is reported`)

				local file = path.format(path.join(tmpDir, `{rule}.luau`))
				fs.writeStringToFile(file, block.code)
				local reported, err = reportedRanges(rule, file)
				assert.neq(reported, nil, `{at}: lute lint could not lint this block: {err}`)
				if not reported then
					continue
				end
				if not expected then
					assert.eq(
						#reported,
						0,
						`{at}: the page says this block is not reported, but it reports {#reported}`
					)
					continue
				end

				assert.eq(#reported > 0, true, `{at}: the page says this block is reported, but nothing is`)
				for _, stat in parser.parse(block.code).root.statements do
					if CONTEXT_STATEMENTS[stat.tag] then
						continue
					end
					local hit = false
					for _, range in reported do
						hit = hit or (range.first <= stat.location.endLine and range.last >= stat.location.beginLine)
					end
					assert.eq(
						hit,
						true,
						`{at}: block line {stat.location.beginLine} is shown as a violation but is not reported`
					)
				end
			end
		end)

		-- A path in `rulepaths` stands for the reader's own copy of the rule, which this test does not have.
		suite:case(`{rule}: sample configs load`, function(assert)
			for _, block in configs do
				if block.code:find("rulepaths") then
					continue
				end
				local dir = path.join(tmpDir, rule)
				fs.createDirectory(path.format(dir), { makeParents = true })
				fs.writeStringToFile(path.format(path.join(dir, ".config.luau")), block.code)
				fs.writeStringToFile(path.format(path.join(dir, "empty.luau")), "")
				local result = process.run({ lutePath, "lint", "empty.luau" }, { cwd = path.format(dir) })
				assert.eq(result.exitcode, 0, `{page}:{block.line}: lute lint fails with this config: {result.stderr}`)
			end
		end)
	end
end)

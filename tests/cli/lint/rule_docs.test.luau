local fs = require("@std/fs")
local path = require("@std/path")
local strext = require("@std/stringext")
local test = require("@std/test")

local docsDir = "docs/cli/lint"

-- Every rule page, and not the lint index, uses the same shape.
local function rulePages(): { string }
	local names = {}
	for _, entry in fs.listDirectory(docsDir) do
		if entry.type == "file" and strext.hasSuffix(entry.name, ".md") and entry.name ~= "index.md" then
			table.insert(names, entry.name)
		end
	end
	table.sort(names)
	return names
end

local function hasTitleField(source: string): boolean
	for line in source:gmatch("[^\n]+") do
		if strext.hasPrefix(strext.trim(line), "title:") then
			return true
		end
	end
	return false
end

test.suite("lint rule docs", function(suite)
	suite:case("pages are titled by a heading and have the same sections", function(assert)
		local pages = rulePages()
		assert.eq(#pages > 0, true)

		for _, name in pages do
			local stem = name:sub(1, #name - 3)
			-- Windows checkouts use CRLF, so compare the text with newlines normalized.
			local raw = fs.readFileToString(path.format(path.join(docsDir, name)))
			local source = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
			local heading = `# {stem}\n`

			assert.eq(hasTitleField(source), false, name)
			assert.eq(source:sub(1, #heading), heading, name)
			assert.neq(source:find("\n## Why this is discouraged\n", 1, true), nil, name)
			assert.neq(source:find("\n## Example violations\n", 1, true), nil, name)
		end
	end)
end)

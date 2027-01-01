local luau = require("@std/luau")
local path = require("@std/path")
local process = require("@std/process")
local test = require("@std/test")

local source = path.join(process.cwd(), "lute", "cli", "commands", "lib", "typedefs.luau")

local function loadTypedefs(suffix: string)
	local fullVersion = if suffix == "" then "1.0.1" else `1.0.1-{suffix}`
	local modules: { [string]: any } = { ["@std/path"] = path, ["@std/process"] = process }
	-- The version global is normally injected when running a CLI command.
	local environment = {
		_G = { version = { version = "1.0.1", versionSuffix = suffix, versionFull = fullVersion } },
		require = function(name: string)
			return modules[name]
		end,
		string = string,
		table = table,
		typeof = typeof,
	}
	return luau.loadModule(source, environment)
end

test.suite("CliLibTypedefs", function(suite)
	suite:case("stable versions keep their existing directory", function(assert)
		local typedefs = loadTypedefs("")
		assert.eq(typedefs.TYPEDEFS_RELATIVE_DIR, "~/.lute/typedefs/1.0.1")
	end)

	suite:case("nightlies with the same base version use separate directories and aliases", function(assert)
		for _, suffix in { "nightly.20261211", "nightly.20261212" } do
			local typedefs = loadTypedefs(suffix)
			local expected = `~/.lute/typedefs/1.0.1-{suffix}`
			assert.eq(typedefs.TYPEDEFS_RELATIVE_DIR, expected)
			assert.eq(typedefs.LUAURC_TEMPLATE.aliases.lute, `{expected}/lute`)
			assert.eq(typedefs.LUAURC_TEMPLATE.aliases.std, `{expected}/std`)
			assert.strContains(typedefs.generateConfigDotLuau("strict"), `"{expected}/std"`)
		end
	end)
end)

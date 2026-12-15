const bundledRules = require("../../../lute/cli/commands/lint/bundledRules")
const fs = require("@std/fs")
const path = require("@std/path")
const process = require("@std/process")
const system = require("@std/system")
const test = require("@std/test")
const testutil = require("../../testutil")

const root = path.join(system.tmpdir(), `lute-bundled-rules-{process.pid()}`)
-- The only file of the install is the executable, so there is no lute source tree to load rules from.
const installedLute = path.format(path.join(root, "install", "lute"))
const project = path.format(path.join(root, "project"))

const NO_ANY_MESSAGE =
	"warning[no_any]: Consider using `unknown` instead of `any` as a type-safe alternative that requires narrowing before use."
const IF_SAME_THEN_ELSE_MESSAGE =
	"warning[if_same_then_else]: This branch has the same body as an earlier branch of the same `if`. Combine the conditions or change one of the bodies."

const function lintWithInstalledLute(args: { string }): process.ProcessResult
	const result = process.run({ installedLute, "lint", "--no-default-lints", table.unpack(args) }, { cwd = project })
	result.stdout = testutil.normalizeLineEndings(result.stdout)
	result.stderr = testutil.normalizeLineEndings(result.stderr)
	return result
end

test.suite("lute lint bundled rules that are off by default", function(suite)
	suite:beforeAll(function()
		fs.createDirectory(path.join(root, "install"), { makeParents = true })
		fs.createDirectory(project, { makeParents = true })
		fs.copy(path.format(process.execPath()), installedLute)
	end)

	suite:afterAll(function()
		fs.removeDirectory(root, { recursive = true })
	end)

	suite:afterEach(function()
		for _, entry in fs.listDirectory(project) do
			const entryPath = path.format(path.join(project, entry.name))
			if entry.type == "dir" then
				fs.removeDirectory(entryPath, { recursive = true })
			else
				fs.remove(entryPath)
			end
		end
	end)

	suite:case("an installed lute enables a rule by name with -r", function(assert)
		fs.writeStringToFile(path.join(project, "violator.luau"), "local x: any = 1\nreturn x\n")

		const result = lintWithInstalledLute({ "-r", "no_any", "violator.luau" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, NO_ANY_MESSAGE, 1)
	end)

	suite:case("an installed lute enables a rule that uses a shared helper by name", function(assert)
		fs.writeStringToFile(
			path.join(project, "violator.luau"),
			[[
local function check(a: number)
	if a > 0 then
		print("positive")
	elseif a < 0 then
		print("positive")
	end
end
return check
]]
		)

		const result = lintWithInstalledLute({ "-r", "if_same_then_else", "violator.luau" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, IF_SAME_THEN_ELSE_MESSAGE, 1)
	end)

	suite:case("an installed lute enables a rule by name with rulepaths in a config", function(assert)
		fs.writeStringToFile(path.join(project, "violator.luau"), "local x: any = 1\nreturn x\n")
		fs.writeStringToFile(
			path.join(project, ".config.luau"),
			[[
return {
	lute = {
		lint = {
			rulepaths = { "no_any" },
		},
	},
}
]]
		)

		const result = lintWithInstalledLute({ "-c", ".config.luau", "violator.luau" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, NO_ANY_MESSAGE, 1)
	end)

	suite:case("an installed lute enables a rule by name with rulepaths in a config override", function(assert)
		fs.writeStringToFile(path.join(project, "violator.luau"), "local x: any = 1\nreturn x\n")
		fs.writeStringToFile(
			path.join(project, ".config.luau"),
			[[
return {
	lute = {
		lint = {
			overrides = {
				{ paths = { "violator.luau" }, rulepaths = { "no_any" } },
			},
		},
	},
}
]]
		)

		const result = lintWithInstalledLute({ "-c", ".config.luau", "violator.luau" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, NO_ANY_MESSAGE, 1)
	end)

	suite:case("a rule enabled by name takes its settings from ruleconfigs", function(assert)
		fs.writeStringToFile(path.join(project, "violator.luau"), "local x: any = 1\nreturn x\n")
		fs.writeStringToFile(
			path.join(project, ".config.luau"),
			[[
return {
	lute = {
		lint = {
			rulepaths = { "no_any" },
			ruleconfigs = { no_any = { off = true } },
		},
	},
}
]]
		)

		const result = lintWithInstalledLute({ "-c", ".config.luau", "violator.luau" })

		assert.eq(result.exitcode, 0)
		assert.strNotContains(result.stdout, NO_ANY_MESSAGE)
	end)

	suite:case("a path that exists wins over a bundled rule name", function(assert)
		fs.writeStringToFile(path.join(project, "violator.luau"), "local x: any = 1\nreturn x\n")
		fs.createDirectory(path.join(project, "no_any"))
		fs.writeStringToFile(
			path.join(project, "no_any", "custom.luau"),
			[[
return table.freeze({
	name = "custom_rule",
	lint = function(cst, sourcepath)
		return {
			{
				lintname = "custom_rule",
				location = cst.location,
				message = "Custom rule ran.",
				severity = "warning",
				sourcepath = sourcepath,
			},
		}
	end,
})
]]
		)

		const result = lintWithInstalledLute({ "-r", "no_any", "violator.luau" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, "warning[custom_rule]: Custom rule ran.", 1)
		assert.strNotContains(result.stdout, NO_ANY_MESSAGE)
	end)

	suite:case("a name that is not a bundled rule is still an error", function(assert)
		fs.writeStringToFile(path.join(project, "violator.luau"), "return 1\n")

		const result = lintWithInstalledLute({ "-r", "not_a_rule", "violator.luau" })

		assert.eq(result.exitcode, 2)
		assert.strContains(result.stderr, "Lint rule at path 'not_a_rule' does not exist")
	end)

	suite:case("every rule file is listed as a default or an optional bundled rule", function(assert)
		const listed: { string } = {}
		for _, name in bundledRules.default do
			table.insert(listed, name)
		end
		for _, name in bundledRules.optional do
			table.insert(listed, name)
		end
		const found: { string } = {}
		for _, entry in
			fs.listDirectory(path.format(path.join(process.cwd(), "lute", "cli", "commands", "lint", "rules")))
		do
			table.insert(found, (entry.name:gsub("%.luau$", "")))
		end
		table.sort(listed)
		table.sort(found)

		assert.eq(listed, found)
	end)
end)

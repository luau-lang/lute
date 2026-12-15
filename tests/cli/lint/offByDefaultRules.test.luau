const fs = require("@std/fs")
const path = require("@std/path")
const process = require("@std/process")
const system = require("@std/system")
const test = require("@std/test")
const testutil = require("../../testutil")

const root = path.join(system.tmpdir(), `lute-off-by-default-{process.pid()}`)
-- The only file of the install is the executable, so the rules can only come from inside it.
const installedLute = path.format(path.join(root, "install", "lute"))
const project = path.format(path.join(root, "project"))

const NO_ANY_MESSAGE =
	"warning[no_any]: Consider using `unknown` instead of `any` as a type-safe alternative that requires narrowing before use."
const IF_SAME_THEN_ELSE_MESSAGE =
	"warning[if_same_then_else]: This branch has the same body as an earlier branch of the same `if`. Combine the conditions or change one of the bodies."

const function lintWithConfig(config: string, source: string): process.ProcessResult
	fs.writeStringToFile(path.join(project, ".config.luau"), config)
	fs.writeStringToFile(path.join(project, "violator.luau"), source)
	const result = process.run({ installedLute, "lint", "violator.luau" }, { cwd = project })
	result.stdout = testutil.normalizeLineEndings(result.stdout)
	result.stderr = testutil.normalizeLineEndings(result.stderr)
	return result
end

test.suite("lute lint rules that are off by default", function(suite)
	suite:beforeAll(function()
		fs.createDirectory(path.join(root, "install"), { makeParents = true })
		fs.createDirectory(project, { makeParents = true })
		fs.copy(path.format(process.execPath()), installedLute)
	end)

	suite:afterAll(function()
		fs.removeDirectory(root, { recursive = true })
	end)

	suite:case("off = false turns one on in an installed lute", function(assert)
		const result = lintWithConfig(
			[[
return { lute = { lint = { ruleconfigs = { no_any = { off = false } } } } }
]],
			"local x: any = 1\nreturn x\n"
		)

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, NO_ANY_MESSAGE, 1)
	end)

	suite:case("off = false turns on one that uses a shared helper", function(assert)
		const result = lintWithConfig(
			[[
return { lute = { lint = { ruleconfigs = { if_same_then_else = { off = false } } } } }
]],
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

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, IF_SAME_THEN_ELSE_MESSAGE, 1)
	end)

	suite:case("off = false in an override turns one on for that override's files", function(assert)
		const result = lintWithConfig(
			[[
return {
	lute = {
		lint = {
			overrides = {
				{ paths = { "violator.luau" }, ruleconfigs = { no_any = { off = false } } },
			},
		},
	},
}
]],
			"local x: any = 1\nreturn x\n"
		)

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stdout, NO_ANY_MESSAGE, 1)
	end)

	suite:case("other settings leave one off", function(assert)
		const result = lintWithConfig(
			[[
return { lute = { lint = { ruleconfigs = { no_any = { severity = "error" } } } } }
]],
			"local x: any = 1\nreturn x\n"
		)

		assert.eq(result.exitcode, 0)
		assert.strNotContains(result.stdout, "no_any")
	end)

	suite:case("off = false for a name lute doesn't have is ignored", function(assert)
		const result = lintWithConfig(
			[[
return { lute = { lint = { ruleconfigs = { not_a_rule = { off = false } } } } }
]],
			"return 1\n"
		)

		assert.eq(result.exitcode, 0)
		assert.eq(result.stderr, "")
	end)
end)

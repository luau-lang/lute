const fs = require("@std/fs")
const path = require("@std/path")
const process = require("@std/process")
const system = require("@std/system")
const test = require("@std/test")
const testutil = require("../../testutil")

const root = path.join(system.tmpdir(), `lute-copied-rules-{process.pid()}`)
-- The only file of the install is the executable, so there is no lute source tree beside it.
const installedLute = path.format(path.join(root, "install", "lute"))
const project = path.format(path.join(root, "project"))
const bundledRules = path.format(path.join(process.cwd(), "lute", "cli", "commands", "lint", "rules"))

const IF_SAME_THEN_ELSE_MESSAGE =
	"warning[if_same_then_else]: This branch has the same body as an earlier branch of the same `if`. Combine the conditions or change one of the bodies."

const LUAURC = [[
{
    "aliases": {
        "lint": "@std/commands/lint/types"
    }
}
]]

test.suite("lute lint rules copied out of lute's source", function(suite)
	suite:beforeAll(function()
		fs.createDirectory(path.join(root, "install"), { makeParents = true })
		fs.createDirectory(path.join(project, "rules"), { makeParents = true })
		fs.copy(path.format(process.execPath()), installedLute)
	end)

	suite:afterAll(function()
		fs.removeDirectory(root, { recursive = true })
	end)

	suite:case("a copied rule that uses a shared helper loads with an installed lute", function(assert)
		fs.writeStringToFile(path.join(project, "rules", ".luaurc"), LUAURC)
		fs.copy(
			path.format(path.join(bundledRules, "if_same_then_else.luau")),
			path.join(project, "rules", "if_same_then_else.luau")
		)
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

		const result = process.run(
			{ installedLute, "lint", "--no-default-lints", "-r", "rules/if_same_then_else.luau", "violator.luau" },
			{ cwd = project }
		)

		assert.eq(result.exitcode, 1)
		assert.strContains(testutil.normalizeLineEndings(result.stdout), IF_SAME_THEN_ELSE_MESSAGE, 1)
	end)
end)

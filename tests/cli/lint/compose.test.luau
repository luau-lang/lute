const compose = require("@commands/lint/compose")
const internalTypes = require("@commands/lint/internaltypes")
const luau = require("@std/luau")
const path = require("@std/path")
const process = require("@std/process")
const test = require("@std/test")

type LintConfig = internalTypes.LintConfig

const fixture = path.join(process.cwd(), "tests", "cli", "lint", "fixtures", "composition")

-- Casts a value to LintConfig, for two kinds of value that don't type-check as one:
-- - the fixture presets, since the checker infers `severity = "error"` in them as `string`, not `"error"`
-- - configs the validation tests make invalid on purpose
const function asConfig(value: unknown): LintConfig
	return value :: LintConfig
end

const legacy = asConfig(require("./fixtures/composition/teamlints/legacy"))
const recommended = asConfig(require("./fixtures/composition/teamlints/recommended"))

const function ruleNames(rules: { read { read name: string } }): { string }
	const names = {}
	for _, rule in rules do
		table.insert(names, rule.name)
	end
	return names
end

test.suite("LintCompose", function(suite)
	suite:case("appliesExtendsBeforeEachLayerAndInOrder", function(assert)
		const presetC: LintConfig = { ignores = { "c" } }
		const presetA: LintConfig = { ignores = { "a" }, extends = { presetC } }
		const presetB: LintConfig = { ignores = { "b" } }

		const composed = compose.compose({ ignores = { "root" }, extends = { presetA, presetB } }, "config", nil)

		assert.eq(composed.ignores, { "c", "a", "b", "root" })
	end)

	suite:case("appliesSharedBaseOnce", function(assert)
		const composed = compose.compose({
			extends = {
				{ name = "a", extends = { recommended }, ruleconfigs = { noFoo = { severity = "info" } } },
				{ name = "b", extends = { recommended } },
			},
		}, "config", nil)

		assert.eq(ruleNames(composed.rules), { "noFoo", "noBar" })
		assert.eq(composed.ruleconfigs.noFoo, { severity = "info" })
	end)

	suite:case("mergesRuleConfigsPerRule", function(assert)
		const composed = compose.compose({
			extends = { recommended, { ruleconfigs = { noBar = { ignores = { "a" } } } } },
			ruleconfigs = { noBar = { off = false, ignores = { "b" } } },
		}, "config", nil)

		assert.eq(composed.ruleconfigs.noBar, { off = false, options = { label = "preset" }, ignores = { "a", "b" } })
	end)

	suite:case("mergingRuleConfigsLeavesLayersUnchanged", function(assert)
		const first: LintConfig = { ruleconfigs = { noBar = { ignores = { "a" } } } }
		const second: LintConfig = { ruleconfigs = { noBar = { ignores = { "b" } } } }

		compose.compose({ extends = { first, second } }, "config", nil)

		assert.eq(first, { ruleconfigs = { noBar = { ignores = { "a" } } } })
		assert.eq(second, { ruleconfigs = { noBar = { ignores = { "b" } } } })
	end)

	suite:case("deepMergesGlobals", function(assert)
		const composed = compose.compose({
			extends = { recommended },
			globals = { team = { size = 3 } },
		}, "config", nil)

		assert.eq(composed.globals, { team = { mode = "base", size = 3 } })
	end)

	suite:case("resolvesPathPresetRulepathsAgainstPreset", function(assert)
		const file = path.format(path.join(fixture, "local-preset.config.luau"))

		const composed = compose.compose({ extends = { "./teamlints/local" } }, "local-preset.config.luau", file)

		assert.eq(composed.rulepaths, { path.format(path.join(fixture, "teamlints", "rules", "noBar.luau")) })
	end)

	suite:case("composesOverridesSeparatelyFromTopLevel", function(assert)
		const composed = compose.compose({
			overrides = { { paths = { "**/sample.luau" }, extends = { recommended } } },
		}, "config", nil)

		assert.eq(#composed.rules, 0)
		assert.eq(composed.overrides[1].paths, { "**/sample.luau" })
		assert.eq(ruleNames(composed.overrides[1].rules), { "noFoo", "noBar" })
	end)

	suite:case("scopesPresetOverridesToEnclosingOverride", function(assert)
		const composed = compose.compose({
			overrides = { { paths = { "**/a/*.luau" }, extends = { legacy } } },
		}, "config", nil)

		assert.eq(composed.ruleconfigs.noFoo, nil)
		assert.eq(#composed.overrides, 1)
		const nested = composed.overrides[1].overrides
		assert.eq(#nested, 1)
		assert.eq(nested[1].paths, { "**/legacy.luau" })
		assert.eq(nested[1].ruleconfigs.noFoo, { severity = "info" })
	end)

	suite:case("rejectsDifferentRulesWithTheSameName", function(assert)
		assert.throwsWith("rule 'noFoo' is defined by both config > team/recommended and config", function()
			compose.compose({
				extends = { recommended },
				rules = { {
					name = "noFoo",
					lint = function()
						return {}
					end,
				} },
			}, "config", nil)
		end)
	end)

	suite:case("namesTheChainInErrors", function(assert)
		assert.throwsWith("my-game > team/x: unknown key 'rulez'", function()
			compose.compose(
				asConfig({ name = "my-game", extends = { { name = "team/x", rulez = {} } } }),
				"config",
				nil
			)
		end)
		assert.throwsWith("my-game > team/x: ignores must be an array of filepath globs", function()
			compose.compose(
				asConfig({ name = "my-game", extends = { { name = "team/x", ignores = "src" } } }),
				"config",
				nil
			)
		end)
		assert.throwsWith("config > overrides[1]: paths is required in an override", function()
			compose.compose(asConfig({ overrides = { { ruleconfigs = {} } } }), "config", nil)
		end)
		assert.throwsWith("config > overrides[1]: paths must contain at least one glob", function()
			compose.compose({ overrides = { { paths = {} } } }, "config", nil)
		end)
	end)

	suite:case("namesRootFieldsByTheirLocationInConfigLuau", function(assert)
		assert.throwsWith("config.lute.lint.ignores must be an array of filepath globs", function()
			compose.compose(asConfig({ ignores = { 1 } }), "config", nil)
		end)
	end)

	suite:case("rejectsExtendsPathsWithoutAConfigFile", function(assert)
		assert.throwsWith(
			"config: extends[1] is a path, but this config's location is unknown; use require instead",
			function()
				compose.compose({ extends = { "./teamlints/recommended" } }, "config", nil)
			end
		)
	end)

	suite:case("detectsCyclesThroughOverrides", function(assert)
		const function composeFixture(name: string)
			const file = path.format(path.resolve(path.join(fixture, name)))
			compose.compose(asConfig(luau.loadModule(file, nil)), name, file)
		end

		assert.throwsWith(
			"override-cycle.config.luau > overrides[1] > ./override-cycle.config: config extends itself",
			composeFixture,
			"override-cycle.config.luau"
		)
		assert.throwsWith(
			"preset-cycle.config.luau > a > overrides[1] > b > a: config extends itself",
			composeFixture,
			"preset-cycle.config.luau"
		)
	end)
end)

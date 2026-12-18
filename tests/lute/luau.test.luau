local test = require("@std/test")

local luau = require("@lute/luau")

test.suite("LuteLuauConfigSuite", function(suite)
	suite:case("extractConfigPrimitivesAndNestedTables", function(assert)
		local config = luau.extractConfig([[
			local prefix = "./packages"
			return {
				name = "demo",
				count = 42,
				ratio = -0.25,
				enabled = true,
				disabled = false,
				missing = nil,
				list = { "a", "b", "c" },
				nested = {
					path = prefix .. "/lib",
					[2] = "two",
					[1.5] = "half",
				},
			}
		]])

		assert.eq(config.name, "demo")
		assert.eq(config.count, 42)
		assert.eq(config.ratio, -0.25)
		assert.eq(config.enabled, true)
		assert.eq(config.disabled, false)
		assert.eq(config.missing, nil)

		local list = config.list :: luau.ConfigTable
		assert.eq(list[1], "a")
		assert.eq(list[2], "b")
		assert.eq(list[3], "c")

		local nested = config.nested :: luau.ConfigTable
		assert.eq(nested.path, "./packages/lib")
		assert.eq(nested[2], "two")
		assert.eq(nested[1.5], "half")
	end)

	suite:case("extractConfigEmptyTable", function(assert)
		local config = luau.extractConfig("return {}")
		assert.eq(next(config), nil)
	end)

	suite:case("extractConfigRejectsInvalidConfigs", function(assert)
		local cases = {
			{ source = "return {", expected = "Expected" },
			{ source = "error('boom')", expected = "boom" },
			{ source = "", expected = "configuration must return exactly one value" },
			{ source = "return {}, {}", expected = "configuration must return exactly one value" },
			{ source = "return 42", expected = "configuration did not return a table" },
			{
				source = "return { fn = function() end }",
				expected = "must be a string, number, boolean, or nested table",
			},
			{
				source = "return { [true] = 'bad key' }",
				expected = "configuration table keys must be strings or numbers",
			},
		}

		for _, testCase in cases do
			local ok, err = pcall(luau.extractConfig, testCase.source)
			assert.eq(ok, false)
			assert.strContains(tostring(err), testCase.expected)
		end
	end)

	suite:case("extractConfigEnforcesSandbox", function(assert)
		local cases = {
			{ source = "require('@std/fs'); return {}", expected = "attempt to call a nil value" },
			{ source = "string.injected = true; return {}", expected = "readonly" },
			{ source = "coroutine.yield(); return {}", expected = "cannot yield" },
		}

		for _, testCase in cases do
			local ok, err = pcall(luau.extractConfig, testCase.source)
			assert.eq(ok, false)
			assert.strContains(tostring(err), testCase.expected)
		end
	end)

	suite:case("extractConfigTimesOut", function(assert)
		local ok, err = pcall(luau.extractConfig, "while true do end")
		assert.eq(ok, false)
		assert.strContains(tostring(err), "configuration execution timed out")

		local coOk, coErr = pcall(
			luau.extractConfig,
			[[
			local co = coroutine.create(function()
				while true do end
			end)
			local resumed, resumeErr = coroutine.resume(co)
			if not resumed then
				error(resumeErr)
			end
			return {}
		]]
		)
		assert.eq(coOk, false)
		assert.strContains(tostring(coErr), "configuration execution timed out")
	end)
end)

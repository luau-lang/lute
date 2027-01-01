local richterm = require("@batteries/richterm")
local test = require("@std/test")

test.suite("richterm", function(suite)
	suite:case("wrapsTextInOpenAndCloseCodes", function(assert)
		assert.eq(richterm.red("one"), "\x1b[31mone\x1b[39m")
		assert.eq(richterm.bold("one"), "\x1b[1mone\x1b[22m")
	end)

	suite:case("keepsTextAfterNestedFormat", function(assert)
		assert.eq(
			richterm.red("one " .. richterm.blue("two") .. " three"),
			"\x1b[31mone \x1b[34mtwo\x1b[31m three\x1b[39m"
		)
	end)

	suite:case("keepsTextBetweenAndAfterSeveralNestedFormats", function(assert)
		assert.eq(
			richterm.red("one " .. richterm.blue("two") .. " three " .. richterm.green("four") .. " five"),
			"\x1b[31mone \x1b[34mtwo\x1b[31m three \x1b[32mfour\x1b[31m five\x1b[39m"
		)
	end)

	suite:case("restoresBoldAfterNestedDim", function(assert)
		assert.eq(
			richterm.bold("one " .. richterm.dim("two") .. " three"),
			"\x1b[1mone \x1b[2mtwo\x1b[22m\x1b[1m three\x1b[22m"
		)
	end)

	suite:case("returnsTextUnchangedWithNocolor", function(assert)
		assert.eq(richterm.red("one", true), "one")
	end)
end)

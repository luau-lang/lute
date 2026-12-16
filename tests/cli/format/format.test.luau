const test = require("@std/test")

const format = require("@commands/format/format")

const function fmt(source: string): string
	return format.formatSource(source)
end

test.suite("FormatPipeline", function(suite)
	suite:case("leaves empty input empty", function(assert)
		assert.eq(fmt(""), "")
	end)

	suite:case("trims leading and trailing whitespace and ends with one newline", function(assert)
		assert.eq(fmt("  local _x = 1\n"), "local _x = 1\n")
		assert.eq(fmt("local x = 1"), "local x = 1\n")
		assert.eq(fmt("local x = 1\n\n\n"), "local x = 1\n")
	end)

	suite:case("does not reformat interior trivia while lowering is verbatim", function(assert)
		assert.eq(fmt("local   x=1\n"), "local   x=1\n")
		assert.eq(fmt("local x = 1\n\n\n\nlocal y = 2\n"), "local x = 1\n\n\n\nlocal y = 2\n")
		assert.eq(fmt("print(  x  )\n"), "print(  x  )\n")
	end)

	suite:case("preserves comments", function(assert)
		assert.eq(fmt("-- lead\nlocal x = 1 -- trail\n"), "-- lead\nlocal x = 1 -- trail\n")
	end)

	suite:case("is idempotent", function(assert)
		const sources = {
			"local   x=1\nlocal a,b = 2,   3\n\n\nprint(  x  )\n",
			"-- lead\nlocal x = 1 -- trail\n",
			"return nil\n",
			"local s = 'single'\nlocal d = \"double\"\n",
		}
		for _, source in sources do
			const once = fmt(source)
			assert.eq(fmt(once), once, `not idempotent for: {source}`)
		end
	end)
end)

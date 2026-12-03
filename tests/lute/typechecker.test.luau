--!strict
local luau = require("@lute/luau")
local stdluau = require("@std/luau")
local test = require("@std/test")

test.suite("TypecheckerApi", function(suite)
	suite:case("returnsTypedDiagnosticsAndIndependentSnapshots", function(assert)
		local checker = luau.typechecker()
		local file = "tests/typechecker-api/main.luau"
		checker:setsource(file, "local value: number = 'bad'\nreturn value\n")
		local diagnostics = checker:check(file)
		assert.eq(#diagnostics, 1)
		assert.eq(diagnostics[1].code, "TypeError")
		assert.eq(diagnostics[1].severity, "error")
		assert.eq(diagnostics[1].range.begin, { line = 0, column = 22 })
		local hover = checker:hover(file, { line = 1, column = 9 })
		assert.that(hover ~= nil)
		checker:setsource(file, "local value: string = 'good'\nreturn value\n")
		assert.eq(#checker:check(file), 0)
		assert.eq((hover :: luau.hover).type, "number")
		assert.eq((checker:hover(file, { line = 1, column = 9 }) :: luau.hover).type, "string")
		assert.eq(
			checker:localbinding(file, { line = 1, column = 9 }),
			{ name = "value", range = { begin = { line = 1, column = 7 }, ["end"] = { line = 1, column = 12 } } }
		)
	end)

	suite:case("stdlibWrapperAndSessionsAreIsolated", function(assert)
		local first = stdluau.typechecker()
		local second = luau.typechecker()
		local file = "tests/typechecker-api/main.luau"
		first:setsource(file, "return 1")
		second:setsource(file, "return 'two'")
		assert.eq(first:source(file), "return 1")
		assert.eq(second:source(file), "return 'two'")
		first:setsource(file, nil)
		assert.eq(first:source(file), nil)
		assert.eq(second:source(file), "return 'two'")
		assert.that(first:source("@lute/io.luau") ~= nil)
	end)

	suite:case("invalidArgumentsDoNotCorruptTheSession", function(assert)
		local checker = luau.typechecker()
		local file = "tests/typechecker-api/main.luau"
		checker:setsource(file, "return 42\n")
		assert.eq(
			pcall(function()
				checker:hover(file, { line = -1, column = 0 })
			end),
			false
		)
		assert.eq(
			pcall(function()
				checker:hover(file, { line = 0, column = 0.5 })
			end),
			false
		)
		assert.eq(
			pcall(function()
				checker:hover(file, { line = math.huge, column = 0 })
			end),
			false
		)
		assert.eq(
			pcall(function()
				checker:setsource("", "")
			end),
			false
		)
		assert.eq(
			pcall(function()
				checker:setsource("a\0b", "")
			end),
			false
		)
		assert.eq(#checker:check(file), 0)
		assert.eq((checker:hover(file, { line = 0, column = 8 }) :: luau.hover).type, "number")
		checker:setsource(file, "local value = 42\nreturn value\n")
		assert.eq(
			pcall(function()
				checker:rename(file, { line = 1, column = 8 }, "new\0name")
			end),
			false
		)
	end)
end)

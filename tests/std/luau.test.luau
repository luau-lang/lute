local fs = require("@std/fs")
local luau = require("@std/luau")
local path = require("@std/path")
local system = require("@std/system")
local test = require("@std/test")

local tmpDir = system.tmpdir()

test.suite("LuauTypeofModuleSuite", function(suite)
	suite:case("typeofModuleReturnsTable", function(assert)
		local testPath = path.join(tmpDir, "typeofModule_test.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(
			testFile,
			[[
			local function example_string(): string
				return "example"
			end

			return {
				example_string_func = example_string,
			}
		]]
		)
		fs.close(testFile)

		local typePack = luau.typeofModule(testPath)
		assert.neq(typePack, nil)
		if not typePack then
			error("typePack should not be nil")
		end

		-- Verify TypePack structure: { head: {type}?, tail: typepack? }
		assert.eq(typePack.tag, "typepack")

		assert.neq(typePack.head, nil)
		if not typePack.head then
			error("typePack.head should not be nil")
		end
		assert.eq(typePack.tail, nil) -- No tail for simple return

		-- Verify head is an array with one element (the table type)
		assert.eq(#typePack.head, 1)

		local returnType = typePack.head[1]
		assert.neq(returnType, nil)
		assert.eq(returnType.tag, "table")

		-- Verify table has properties
		assert.neq(returnType.properties, nil)

		-- Find the example_string_func property
		local foundProperty = false
		for name, prop in pairs(returnType.properties) do
			if name == "example_string_func" then
				foundProperty = true
				assert.neq(prop.read, nil)
				local funcType = prop.read
				if not funcType then
					error("Function type should not be nil")
				end

				assert.eq(funcType.tag, "function")
				-- Verify function returns string
				assert.neq(funcType.returns, nil)
				assert.neq(funcType.returns.head, nil)
				if not funcType.returns.head then
					error("Function.returns.head should not be nil")
				end

				assert.eq(#funcType.returns.head, 1)
				assert.eq(funcType.returns.head[1].tag, "string")
				break
			end
		end
		assert.eq(foundProperty, true, "Should find example_string_func property")
	end)

	suite:case("typeofModuleReturnsTypepackWithMultipleValues", function(assert)
		local testPath = path.join(tmpDir, "typeofModule_multiple.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(
			testFile,
			[[
			return "hello", 42, true
		]]
		)
		fs.close(testFile)

		local typePack = luau.typeofModule(testPath)
		assert.neq(typePack, nil)
		if not typePack then
			error("typePack should not be nil")
		end

		-- Verify TypePack structure: { head: {type}?, tail: typepack? }
		assert.eq(typePack.tag, "typepack")

		-- Head: string, number, boolean
		assert.neq(typePack.head, nil)
		if not typePack.head then
			error("typePack.head should not be nil")
		end
		assert.eq(#typePack.head, 3)
		assert.eq(typePack.tail, nil)

		assert.eq(typePack.head[1].tag, "string")
		assert.eq(typePack.head[2].tag, "number")
		assert.eq(typePack.head[3].tag, "boolean")
	end)

	suite:case("typeofModuleReturnsTypepackWithVariadicTail", function(assert)
		local testPath = path.join(tmpDir, "typeofModule_variadic.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(
			testFile,
			[[
			local function variadic_func(...: string): ...string
				return ...
			end
			return variadic_func
		]]
		)
		fs.close(testFile)

		local typePack = luau.typeofModule(testPath)
		assert.neq(typePack, nil)
		if not typePack then
			error("typePack should not be nil")
		end

		assert.eq(typePack.tag, "typepack")

		assert.neq(typePack.head, nil)
		if not typePack.head then
			error("typePack.head should not be nil")
		end
		assert.eq(#typePack.head, 1)

		local funcType = typePack.head[1]
		assert.eq(funcType.tag, "function")
		assert.neq(funcType.returns, nil)

		assert.eq(funcType.returns.tag, "variadic")

		assert.neq(funcType.returns.type, nil)
		if not funcType.returns.type then
			error("Function.returns.type should not be nil")
		end
		assert.eq(funcType.returns.type.tag, "string")
	end)

	suite:case("resolveModule", function(assert)
		local testPath = path.join(tmpDir, "resolvemodule_test.luau")
		local testFile = fs.open(testPath, "w+")

		fs.write(testFile, 'print("Hello, World!")')
		local resolvedPath = luau.resolveModule("@self", testPath)
		fs.close(testFile)

		local expected = path.format(testPath):gsub("\\", "/")
		assert.eq(resolvedPath, expected)
	end)

	suite:case("resolveModuleBareDirectoryNotAmbiguous", function(assert)
		-- Reproduces the structure from issue #1279:
		-- project/
		-- ├── root.luau
		-- ├── foo.luau
		-- └── Foo/
		--     └── bar.luau
		local projectDir = path.join(tmpDir, "resolvemodule_baredir")
		if fs.exists(projectDir) then
			fs.removeDirectory(projectDir, { recursive = true })
		end
		fs.createDirectory(projectDir)

		local rootPath = path.join(projectDir, "root.luau")
		fs.writeStringToFile(rootPath, 'return require("./foo")')

		local fooPath = path.join(projectDir, "foo.luau")
		fs.writeStringToFile(fooPath, 'return "foo"')

		local fooDirPath = path.join(projectDir, "Foo")
		fs.createDirectory(fooDirPath)
		fs.writeStringToFile(path.join(fooDirPath, "bar.luau"), 'return "bar"')

		-- ./foo should resolve to foo.luau (bare Foo/ directory is not a module)
		local resolvedFoo = luau.resolveModule("./foo", rootPath)
		local expectedFoo = path.format(fooPath):gsub("\\", "/")
		assert.eq(resolvedFoo, expectedFoo)

		-- ./Foo/bar should resolve to Foo/bar.luau
		local resolvedBar = luau.resolveModule("./Foo/bar", rootPath)
		local expectedBar = path.format(path.join(fooDirPath, "bar.luau")):gsub("\\", "/")
		assert.eq(resolvedBar, expectedBar)
	end)

	suite:case("resolveModuleDirectoryWithInitIsAmbiguous", function(assert)
		-- When a directory has an init file, it is ambiguous with a sibling file.
		local projectDir = path.join(tmpDir, "resolvemodule_ambiguous")
		if fs.exists(projectDir) then
			fs.removeDirectory(projectDir, { recursive = true })
		end
		fs.createDirectory(projectDir)

		local rootPath = path.join(projectDir, "root.luau")
		fs.writeStringToFile(rootPath, 'return require("./foo")')

		fs.writeStringToFile(path.join(projectDir, "foo.luau"), 'return "foo_file"')

		local fooDirPath = path.join(projectDir, "foo")
		fs.createDirectory(fooDirPath)
		fs.writeStringToFile(path.join(fooDirPath, "init.luau"), 'return "foo_init"')

		-- ./foo should be ambiguous (both foo.luau and foo/init.luau exist)
		local ok, err = pcall(luau.resolveModule, "./foo", rootPath)
		assert.eq(ok, false)
		assert.strContains(tostring(err), "ambiguous")
	end)
end)

test.suite("LuauRequiresSuite", function(suite)
	suite:case("requiresSingle", function(assert)
		local depPath = path.join(tmpDir, "requires_dep.luau")
		local depFile = fs.open(depPath, "w+")
		fs.write(depFile, 'return "dep"')
		fs.close(depFile)

		local testPath = path.join(tmpDir, "requires_test.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(testFile, 'local dep = require("./requires_dep")\nreturn dep')
		fs.close(testFile)

		local results = luau.requires(testPath)
		assert.eq(#results, 1)
		assert.eq(results[1].requirePath, "./requires_dep")
		assert.neq(results[1].resolvedPath, nil)
		assert.neq(results[1].requireExpr, nil)
		assert.eq(results[1].requireExpr.func.tag, "global")
	end)

	suite:case("requiresMultiple", function(assert)
		local depAPath = path.join(tmpDir, "requires_dep_a.luau")
		local depAFile = fs.open(depAPath, "w+")
		fs.write(depAFile, 'return "a"')
		fs.close(depAFile)

		local depBPath = path.join(tmpDir, "requires_dep_b.luau")
		local depBFile = fs.open(depBPath, "w+")
		fs.write(depBFile, 'return "b"')
		fs.close(depBFile)

		local testPath = path.join(tmpDir, "requires_multiple.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(testFile, 'local a = require("./requires_dep_a")\nlocal b = require("./requires_dep_b")\nreturn a, b')
		fs.close(testFile)

		local results = luau.requires(testPath)
		assert.eq(#results, 2)
		assert.eq(results[1].requirePath, "./requires_dep_a")
		assert.eq(results[2].requirePath, "./requires_dep_b")
	end)

	suite:case("requiresUnresolvable", function(assert)
		local testPath = path.join(tmpDir, "requires_unresolvable.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(testFile, 'local x = require("./fake_module")\nreturn x')
		fs.close(testFile)

		local results = luau.requires(testPath)
		assert.eq(#results, 1)
		assert.eq(results[1].requirePath, "./fake_module")
		assert.eq(results[1].resolvedPath, nil)
		assert.neq(results[1].requireExpr, nil)
	end)

	suite:case("requiresNone", function(assert)
		local testPath = path.join(tmpDir, "requires_none.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(testFile, "local x = 42\nreturn x")
		fs.close(testFile)

		local results = luau.requires(testPath)
		assert.eq(#results, 0)
	end)

	suite:case("requiresDynamic", function(assert)
		local testPath = path.join(tmpDir, "requires_dynamic.luau")
		local testFile = fs.open(testPath, "w+")
		fs.write(testFile, 'local modName = "./something"\nlocal x = require(modName)\nreturn x')
		fs.close(testFile)

		local results = luau.requires(testPath)
		assert.eq(#results, 1)
		assert.eq(results[1].requirePath, "modName")
		assert.eq(results[1].resolvedPath, nil)
		assert.neq(results[1].requireExpr, nil)
	end)
end)

test.suite("LuauConfigSuite", function(suite)
	suite:case("extractConfig", function(assert)
		local config = luau.extractConfig([[
			return {
				languagemode = "strict",
				nested = { count = 3 },
			}
		]])

		assert.eq(config.languagemode, "strict")
		assert.eq((config.nested :: luau.ConfigTable).count, 3)
	end)

	suite:case("loadConfigReadsFromPathAndString", function(assert)
		local configPath = path.join(tmpDir, "extract_config_test.luau")
		fs.writeStringToFile(
			configPath,
			[[
			return {
				languagemode = "strict",
				aliases = {
					app = "./src",
				},
			}
		]]
		)

		local fromPath = luau.loadConfig(configPath)
		assert.eq(fromPath.languagemode, "strict")
		assert.eq((fromPath.aliases :: luau.ConfigTable).app, "./src")

		local fromString = luau.loadConfig(path.format(configPath))
		assert.eq(fromString.languagemode, "strict")
		assert.eq((fromString.aliases :: luau.ConfigTable).app, "./src")
	end)

	suite:case("loadConfigMissingFileErrors", function(assert)
		local missingPath = path.join(tmpDir, "does_not_exist_extract_config.luau")
		local ok, err = pcall(luau.loadConfig, missingPath)
		assert.eq(ok, false)
		assert.strContains(tostring(err), "Error opening file")
	end)
end)

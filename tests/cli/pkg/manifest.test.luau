local fs = require("@std/fs")
local manifest = require("@commands/pkg/loom-core/src/manifest")
local path = require("@std/path")
local system = require("@std/system")
local test = require("@std/test")

local workingDirectory = path.join(system.tmpdir(), "lute-pkg-manifest")
local manifestPath = path.join(workingDirectory, "pkg.luau")

local function writeManifest(contents: string)
	fs.writeStringToFile(manifestPath, contents)
end

local function parseError<T...>(parse: (T...) -> manifest.ProjectManifest, ...: T...): string
	local ok, result = pcall(parse, ...)
	assert(not ok, "Expected manifest parsing to fail")
	return tostring(result)
end

test.suite("PackageManifest", function(suite)
	suite:beforeEach(function()
		if fs.exists(workingDirectory) then
			fs.removeDirectory(workingDirectory, { recursive = true })
		end
		fs.createDirectory(workingDirectory)
	end)

	suite:case("parsesRegistryAndShorthandRegistryDependency", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		dependencies = {
			citrus = "^1.0.0",
		},
	},
	registry = "https://registry.example.com",
}
]])

		local parsed = manifest.parseFile(path.format(manifestPath))
		local citrus = parsed.package.dependencies.citrus
		local registryCitrus = citrus :: manifest.RegistryDependencySpec

		assert.eq(parsed.registry, "https://registry.example.com")
		assert.eq(registryCitrus.name, "citrus")
		assert.eq(registryCitrus.sourceKind, "registry")
		assert.eq(registryCitrus.source, "citrus")
		assert.eq(registryCitrus.version, "^1.0.0")
	end)

	suite:case("computesManifestAndConfigData", function(assert)
		writeManifest([[return { common = { version = table.concat({"2", "3", "4"}, ".") } }]])
		fs.writeStringToFile(
			path.join(workingDirectory, ".config.luau"),
			[[
assert(require == nil)
return { luau = { aliases = { fruit = string.lower("./PKG") } } }]]
		)
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(member)
		local filename = path.format(path.join(member, "pkg.luau"))
		fs.writeStringToFile(
			filename,
			[[return { package = { name = string.lower('APPLE'), version = require('@fruit').common.version } }]]
		)
		local package = manifest.parseFile(filename).package
		assert.eq(package.name, "apple")
		assert.eq(package.version, "2.3.4")
	end)

	suite:case("importsLocalManifestsFromAnyDirectory", function(assert)
		local shared = path.join(workingDirectory, ".local", "Shared Packages")
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(shared, { makeParents = true })
		fs.createDirectory(member)
		local target = path.format(path.join(shared, "pkg.luau"))
		fs.writeStringToFile(target, [[return { package = { name = "shared", version = "1.0.0" } }]])
		local filename = path.format(path.join(member, "pkg.luau"))
		for _, spec in { "../.local/Shared Packages/pkg", target } do
			fs.writeStringToFile(filename, string.format("return require(%q)", spec))
			assert.eq(manifest.parseFile(filename).package.name, "shared")
		end
	end)

	suite:case("importsFromAComputedDirectoryAlias", function(assert)
		local shared = path.join(workingDirectory, "Shared Packages")
		fs.createDirectory(shared)
		fs.writeStringToFile(
			path.join(shared, "pkg.luau"),
			[[return { package = { name = 'shared', version = '1.0.0' } }]]
		)
		fs.writeStringToFile(
			path.join(workingDirectory, ".config.luau"),
			[[assert(require == nil); return { luau = { aliases = { shared = './Shared ' .. 'Packages' } } }]]
		)
		writeManifest([[return require('@shared/pkg')]])
		assert.eq(manifest.parseFile(path.format(manifestPath)).package.name, "shared")
	end)

	suite:case("inheritsThroughChainedConfigAliases", function(assert)
		writeManifest([[return { common = { version = '2.3.4' } }]])
		fs.writeStringToFile(path.join(workingDirectory, ".luaurc"), [[{"aliases":{"defaults":"./pkg"}}]])
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(member)
		fs.writeStringToFile(
			path.join(member, ".config.luau"),
			[[assert(require == nil); return { luau = { aliases = { workspace = '@' .. 'defaults' } } }]]
		)
		local filename = path.format(path.join(member, "pkg.luau"))
		fs.writeStringToFile(
			filename,
			[[return { package = { name = 'apple', version = require('@workspace').common.version } }]]
		)
		assert.eq(manifest.parseFile(filename).package.version, "2.3.4")
	end)

	suite:case("rejectsAmbiguousConfigFiles", function(assert)
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(member)
		writeManifest("return { package = {} }")
		fs.writeStringToFile(path.join(member, ".luaurc"), [[{"aliases":{"workspace":"../pkg"}}]])
		fs.writeStringToFile(
			path.join(member, ".config.luau"),
			[[return { luau = { aliases = { workspace = '../pkg' } } }]]
		)
		local filename = path.format(path.join(member, "pkg.luau"))
		fs.writeStringToFile(filename, [[return require('@workspace')]])
		assert.throwsWith("(ambiguous configuration file)", manifest.parseFile, filename, nil)
	end)

	suite:case("rejectsAmbiguousManifestModules", function(assert)
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(member)
		for _, name in { "pkg.lua", "pkg.luau" } do
			fs.writeStringToFile(path.join(member, name), "return { package = {} }")
		end
		writeManifest([[return require('./member/pkg')]])
		assert.throwsWith("(ambiguous)", manifest.parseFile, path.format(manifestPath), nil)
	end)

	suite:case("reportsTheOriginalErrorWhenAnImportIsRetried", function(assert)
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(member)
		fs.writeStringToFile(path.join(member, "pkg.luau"), [[error("invalid version")]])
		writeManifest([[pcall(require, './member/pkg'); return require('./member/pkg')]])
		assert.throwsWith("invalid version", manifest.parseFile, path.format(manifestPath), nil)
	end)

	suite:case("onlyImportsPackageManifests", function(assert)
		fs.writeStringToFile(path.join(workingDirectory, "helper.luau"), "return { package = {} }")
		fs.writeStringToFile(
			path.join(workingDirectory, ".config.luau"),
			[[return { luau = { aliases = { helper = "./helper" } } }]]
		)
		for _, spec in { "./helper", "@helper" } do
			writeManifest(`return require("{spec}")`)
			assert.throwsWith("must target pkg.luau", manifest.parseFile, path.format(manifestPath), nil)
		end
		writeManifest([[return require('./helper.luau')]])
		assert.throwsWith(
			'could not resolve child component "helper.luau"',
			manifest.parseFile,
			path.format(manifestPath),
			nil
		)
	end)

	suite:case("enforcesVmAndPlainDataLimits", function(assert)
		for _, example in
			{
				{ "while true do end", "time limit" },
				{ "local text = 'ab'; for _ = 1, 30 do text ..= text end; return { text }", "memory" },
				{ "local t = {}; t.self = t; return t", "cyclic" },
				{ "return { unused = function() end }", "plain data" },
				{ "return {}, {}", "exactly one table" },
				{ "error({})", "non-string error" },
				{ "coroutine.yield({})", "cannot yield" },
			}
		do
			assert.throwsWith(example[2], manifest.parseString, example[1])
		end
	end)

	suite:case("usesConfigCompilationForManifestStrings", function(assert)
		local source = [[--!optimize 2
@native local function version() return string.format("%d.2.3", math.floor(1.5)) end
assert(require == nil)
return { package = { name = 'apple', version = version() } }]]
		assert.eq(manifest.parseString(source).package.version, "1.2.3")
	end)

	suite:case("deniesHostCapabilitiesInFileAndStringManifests", function(assert)
		for _, expression in
			{
				'require("@std/fs")',
				'require("@lute/net/client")',
				'require("@std/process")',
				"loadstring('return 1')",
			}
		do
			local source = "local unused = " .. expression .. "\nreturn { package = {} }"
			writeManifest(source)
			assert.strContains(parseError(manifest.parseFile, path.format(manifestPath), nil), "manifest")
			assert.strContains(parseError(manifest.parseString, source), "manifest")
		end
	end)

	suite:case("keepsFetchedManifestImportsInsideTheCheckout", function(assert)
		local checkout = path.join(workingDirectory, "checkout")
		local member = path.join(checkout, "apple")
		fs.createDirectory(member, { makeParents = true })
		writeManifest("return { package = {} }")
		fs.writeStringToFile(path.join(checkout, "pkg.luau"), "return { package = {}, common = '1.2.3' }")
		local childPath = path.format(path.join(member, "pkg.luau"))
		local function checkoutError(): string
			return parseError(manifest.parseFile, childPath, path.format(checkout))
		end
		fs.writeStringToFile(childPath, [[return { package = { name = 'apple', version = require('../pkg').common } }]])
		assert.eq(manifest.parseFile(childPath, path.format(checkout)).package.version, "1.2.3")
		fs.writeStringToFile(childPath, [[return require('../../pkg')]])
		assert.strContains(checkoutError(), "outside checkout")
		fs.writeStringToFile(
			path.join(checkout, ".config.luau"),
			[[return { luau = { aliases = { outside = "../pkg" } } }]]
		)
		fs.writeStringToFile(childPath, [[return require('@outside')]])
		assert.strContains(checkoutError(), "outside checkout")
		fs.writeStringToFile(childPath, [[return require('./pkg')]])
		assert.strContains(checkoutError(), "cyclic manifest import")
	end)

	suite:case("rejectsSymlinkedManifestsWhenReadDirectlyOrImported", function(assert)
		local member = path.join(workingDirectory, "member")
		fs.createDirectory(member)
		fs.writeStringToFile(path.join(member, "manifest.luau"), "return { package = {} }")
		local link = path.join(member, "pkg.luau")
		fs.symbolicLink("manifest.luau", link)
		writeManifest([[return require('./member/pkg')]])

		assert.strContains(parseError(manifest.parseFile, path.format(link), nil), "non-symlink")
		assert.strContains(parseError(manifest.parseFile, path.format(manifestPath), nil), "non-symlink")
		assert.strContains(parseError(manifest.parseFile, path.format(link), path.format(member)), "non-symlink")
	end)

	suite:case("rejectsNulBytesInManifestPaths", function(assert)
		writeManifest("return { package = {} }")
		local filename = path.format(manifestPath)
		assert.throwsWith("NUL byte", manifest.parseFile, filename .. "\0ignored", nil)
		assert.throwsWith("NUL byte", manifest.parseFile, filename, path.format(workingDirectory) .. "\0ignored")
	end)

	suite:case("rejectsUnboundedMetadataExpansion", function(assert)
		local source = { "local data = {}" }
		for _ = 1, 30 do
			table.insert(source, "local data = { data, data }")
		end
		table.insert(source, "return { package = { metadata = data } }")
		assert.throwsWith("expanded manifest data limit exceeded", manifest.parseString, table.concat(source, "\n"))
	end)

	suite:case("normalizesPackageContentRoot", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		content_root = "./src/../src",
	},
}
]])

		local package = manifest.parseFile(path.format(manifestPath)).package
		assert.eq(package.contentRoot, "src")
	end)

	suite:case("parsesPackageFilesPatterns", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		files = { "*.luau", "!**/*.spec.luau", "!**/__tests__/" },
	},
}
]])

		local package = manifest.parseFile(path.format(manifestPath)).package
		assert.eq(package.files, { "*.luau", "!**/*.spec.luau", "!**/__tests__/" })
	end)

	suite:case("parsesNamedExports", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		exports = {
			ChatEventReceiver = "Components/EventReceivers/ChatEventReceiver",
			["ui/ChatWindow"] = "Components/ChatWindow",
		},
	},
}
]])

		local exports = manifest.parseFile(path.format(manifestPath)).package.exports :: manifest.Exports
		assert.eq(exports.ChatEventReceiver, "Components/EventReceivers/ChatEventReceiver")
		assert.eq(exports["ui/ChatWindow"], "Components/ChatWindow")
	end)

	suite:case("normalizesAnOmittedExportsFieldToAnEmptyMap", function(assert)
		writeManifest([[return { package = { name = "root", version = "0.0.0", exports = {} } }]])
		assert.eq(manifest.parseFile(path.format(manifestPath)).package.exports, {})

		writeManifest([[return { package = { name = "root", version = "0.0.0" } }]])
		assert.eq(manifest.parseFile(path.format(manifestPath)).package.exports, {})
		assert.that(manifest.exportsEqual(nil, {}))
	end)

	suite:case("rejectsMalformedExportMaps", function(assert)
		for _, exports in
			{
				[[{ bad = "../private" }]],
				[[{ ["nested//name"] = "target" }]],
				[[{ Public = "target.luau" }]],
				[[{ Public = "folder/init" }]],
				[[{ ["@alias"] = "target" }]],
				[[{ Public = "@self/target" }]],
				[[{ Public = "foo@bar" }]],
				[[{ "not-a-map" }]],
			}
		do
			writeManifest(`return \{ package = \{ name = "root", version = "0.0.0", exports = {exports} \} \}`)
			assert.throws(function()
				manifest.parseFile(path.format(manifestPath))
			end)
		end
	end)

	suite:case("normalizesPackageReadme", function(assert)
		fs.createDirectory(path.join(workingDirectory, "docs"))
		fs.writeStringToFile(path.join(workingDirectory, "docs", "overview.md"), "overview\n")
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		readme = "./docs/../docs/overview.md",
	},
}
]])

		assert.eq(
			manifest.parseFile(path.format(manifestPath)).package.readme,
			path.format(path.join("docs", "overview.md"))
		)

		writeManifest([[return {
	package = { name = "root", version = "0.0.0" },
}
]])
		fs.writeStringToFile(path.join(workingDirectory, "README.md"), "default\n")
		assert.eq(manifest.parseFile(path.format(manifestPath)).package.readme, nil)
	end)

	suite:case("rejectsANonStringPackageReadme", function(assert)
		writeManifest([[return {
	package = { name = "root", version = "0.0.0", readme = false },
}
]])
		assert.throwsWith("Expected 'readme' to be a non-empty string", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("allowsAPackageReadmeOutsideThePackageDirectory", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		readme = "../private.md",
	},
}
]])

		assert.eq(
			manifest.parseFile(path.format(manifestPath)).package.readme,
			path.format(path.join("..", "private.md"))
		)
	end)

	suite:case("acceptsOpaquePackageMetadata", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		metadata = { authors = { "Alice <alice@example.com>" }, visibility = false },
	},
}
]])

		local metadata = manifest.parseFile(path.format(manifestPath)).package.metadata :: any
		assert.eq(metadata.authors, { "Alice <alice@example.com>" })
		assert.eq(metadata.visibility, false)
	end)

	suite:case("rejectsNonArrayPackageFiles", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		files = "*.luau",
	},
}
]])

		assert.throwsWith("Expected 'files' field in package manifest to be an array of strings", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("rejectsNonStringPackageFilesPattern", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		files = { "*.luau", 1 },
	},
}
]])

		assert.throwsWith("Expected 'files' field in package manifest to be an array of strings", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("rejectsUnsafePackageContentRoot", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		content_root = "../src",
	},
}
]])

		assert.throwsWith("'content_root' must stay inside the package directory", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("rejectsWindowsPathsInPackageContentRoot", function(assert)
		if not system.win32 then
			return
		end

		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		content_root = "..\\private",
	},
}
]])

		assert.throwsWith("'content_root' must stay inside the package directory", function()
			manifest.parseFile(path.format(manifestPath))
		end)

		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		content_root = "C:/private",
	},
}
]])

		assert.throwsWith("'content_root' must be relative to the package directory", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("rejectsAnEmptyPackageName", function(assert)
		writeManifest([[return {
	package = {
		name = "",
		version = "0.0.0",
	},
}
]])

		assert.throwsWith("Expected 'name' field in package manifest to be a non-empty string", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("rejectsAnEmptyPackageVersion", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "",
	},
}
]])

		assert.throwsWith("Expected 'version' field in package manifest to be a non-empty string", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("usesExplicitRegistrySourceAsThePackageName", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		dependencies = {
			myCitrus = {
				sourceKind = "registry",
				source = "org/citrus",
				version = "^1.0.0",
			},
		},
	},
}
]])

		local parsed = manifest.parseFile(path.format(manifestPath))
		local citrus = parsed.package.dependencies.myCitrus

		assert.eq(citrus.name, "org/citrus")
		assert.eq(citrus.source, "org/citrus")
	end)

	suite:case("preservesOptionalPublishVersionsForSourceDependencies", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		dependencies = {
			pathDependency = { sourceKind = "path", source = "./path", version = "^1.2.3" },
			gitDependency = { sourceKind = "github", source = "owner/repo", rev = "revision", version = ">=2.0.0 <3.0.0" },
		},
	},
}
]])

		local dependencies = (manifest.parseFile(path.format(manifestPath)).package :: manifest.PackageManifest).dependencies
		assert.eq((dependencies.pathDependency :: manifest.PathDependencySpec).version, "^1.2.3")
		assert.eq((dependencies.gitDependency :: manifest.GitHubDependencySpec).version, ">=2.0.0 <3.0.0")
	end)

	suite:case("rejectsNonStringPublishVersionForSourceDependencies", function(assert)
		writeManifest([[return { package = { name = "root", version = "0.0.0", dependencies = {
	pathDependency = { sourceKind = "path", source = "./path", version = 1 },
} } }]])

		assert.throwsWith(
			"Optional 'version' field in dependency spec for 'pathDependency' in dependencies expected to be a string",
			function()
				manifest.parseFile(path.format(manifestPath))
			end
		)
	end)

	suite:case("rejectsExplicitNameForRegistryDependency", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
		dependencies = {
			myCitrus = {
				sourceKind = "registry",
				name = "citrus",
				source = "org/citrus",
				version = "^1.0.0",
			},
		},
	},
}
]])

		assert.throwsWith(
			"Registry dependency 'myCitrus' in dependencies does not support a 'name' field; use 'source' for the registry package name",
			function()
				manifest.parseFile(path.format(manifestPath))
			end
		)
	end)

	suite:case("rejectsNonStringRegistry", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "0.0.0",
	},
	registry = 1,
}
]])

		assert.throwsWith("Expected 'registry' field to be a string URL", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("allowsAnIdentityLessManifest", function(assert)
		writeManifest([[return {
	package = {
		dependencies = {
			apple = {
				sourceKind = "github",
				source = "https://github.com/example/fruits",
				rev = "v1.0.0",
				target = "./modules/../package",
			},
		},
	},
}]])

		local parsed = manifest.parseFile(path.format(manifestPath))
		local apple = parsed.package.dependencies.apple :: manifest.GitHubDependencySpec
		assert.eq(parsed.package.name, nil)
		assert.eq(parsed.package.version, nil)
		assert.eq(apple.target, "package")
	end)

	suite:case("rejectsNonEmptyExportsOnAVirtualPackage", function(assert)
		writeManifest([[return { package = { exports = { Public = "target" } } }]])
		assert.throwsWith("Virtual package manifests may not declare non-empty 'exports'", function()
			manifest.parseFile(path.format(manifestPath))
		end)
	end)

	suite:case("rejectsGitHubTargetOutsideTheRepository", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "1.0.0",
		dependencies = {
			apple = {
				sourceKind = "github",
				source = "https://github.com/example/fruits",
				rev = "v1.0.0",
				target = "../apple",
			},
		},
	},
}]])

		assert.throwsWith(
			"'target' for github dependency 'apple' in dependencies must stay inside the repository",
			function()
				manifest.parseFile(path.format(manifestPath))
			end
		)
	end)

	suite:case("rejectsTargetForPathDependencies", function(assert)
		writeManifest([[return {
	package = {
		name = "root",
		version = "1.0.0",
		dependencies = {
			apple = {
				sourceKind = "path",
				source = "./modules/apple",
				target = "package",
			},
		},
	},
}]])

		assert.throwsWith(
			"Path dependency 'apple' in dependencies does not support a 'target' field; point 'source' directly at the package",
			function()
				manifest.parseFile(path.format(manifestPath))
			end
		)
	end)

	suite:case("requiresDependencyManifestsToHaveBothNameAndVersion", function(assert)
		writeManifest([[return {
	package = {
		name = "apple",
	},
}]])

		assert.throwsWith(
			"Package manifest must specify both 'name' and 'version', or neither for a virtual package",
			function()
				manifest.parseFile(path.format(manifestPath))
			end
		)
	end)
end)

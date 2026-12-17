local fs = require("@std/fs")
local manifest = require("@commands/pkg/loom-core/src/manifest")
local path = require("@std/path")
local process = require("@std/process")
local publishArtifact = require("@commands/pkg/loom-core/src/publishartifact")
local publishManifest = require("@commands/pkg/loom-core/src/publish")
local server = require("@lute/net/server")
local system = require("@std/system")
local test = require("@std/test")
local unzip = require("@commands/pkg/loom-core/extern/unzip")

local workingDirectory = path.join(system.tmpdir(), `lute-pkg-publish-command-{process.pid()}`)
local lutePath = path.format(process.execPath())

local function writeFile(file: path.Path, contents: string)
	fs.createDirectory(path.dirname(file), { makeParents = true })
	fs.writeStringToFile(file, contents)
end

local function writeManifest(directory: path.Path, contents: string)
	writeFile(path.join(directory, "pkg.luau"), contents)
end

local function writePackage(directory: path.Path, name: string, version: string?)
	writeManifest(directory, `return \{ package = \{ name = "{name}", version = "{version or "1.2.3"}" \} \}`)
end

local function run(directory: path.Path, ...: string): process.ProcessResult
	return process.run({ lutePath, "pkg", "publish", ... }, {
		cwd = path.format(directory),
		env = process.env,
	})
end

local function install(directory: path.Path, ...: string)
	local result = process.run({ lutePath, "pkg", "install", ... }, { cwd = path.format(directory) })
	assert(result.exitcode == 0, result.stderr)
end

local function writeRegistryCredentialProvider(domain: string, token: string)
	writeFile(
		path.join(workingDirectory, ".config.luau"),
		[[return {
		lute = {
			credentials = {
				providers = { "./credentials.luau" },
			},
		},
	}
]]
	)
	writeFile(
		path.join(workingDirectory, "credentials.luau"),
		'return {\n\thost = "' .. domain .. '",\n\tresolve = function()\n\t\treturn "' .. token .. '"\n\tend,\n}\n'
	)
end

local function writeVirtualRoot(directory: path.Path, memberSource: string, registryUrl: string?)
	local registryField = if registryUrl then `registry = "{registryUrl}",` else ""
	writeManifest(
		directory,
		string.format(
			[[return { %s common = table.freeze({ version = "2.3.4" }), package = {
	dependencies = { second = { sourceKind = "path", source = %q } },
} }]],
			registryField,
			memberSource
		)
	)
end

local function writeAliasedMember(directory: path.Path, configDirectory: path.Path, alias: string)
	writeFile(
		path.join(configDirectory, ".config.luau"),
		string.format([[return { luau = { aliases = { fruit = %q } } }]], alias)
	)
	writeManifest(
		directory,
		[[local root = require("@fruit")
return { registry = root.registry, package = { name = "second", version = root.common.version } }]]
	)
end

local function writeVirtualPackage(registryUrl: string?): path.Path
	writeVirtualRoot(workingDirectory, "./second", registryUrl)
	local second = path.join(workingDirectory, "second")
	writeManifest(
		second,
		[[local root = require("../pkg")
return {
	registry = root.registry,
	package = {
		name = "second",
		version = root.common.version,
		dependencies = {
			alias = { name = "vendor/library", sourceKind = "path", source = "../library", version = "^1.0.0" },
		},
		dev_dependencies = { dev = { sourceKind = "path", source = "../dev" } },
	},
}]]
	)
	return second
end

local function readEntry(reader: unzip.ZipReader, name: string): string
	local entry = reader:findEntry(name)
	assert(entry ~= nil, `Missing ZIP entry '{name}'`)
	return reader:extract(entry :: unzip.ZipEntry, { type = "text" }) :: string
end

test.suite("LutePkgPublish", function(suite)
	local closeServer: (() -> boolean)? = nil

	suite:beforeEach(function()
		fs.createDirectory(workingDirectory)
	end)

	suite:afterEach(function()
		if closeServer then
			closeServer()
			closeServer = nil
		end
		fs.removeDirectory(workingDirectory, { recursive = true })
	end)

	suite:case("showsHelpWithoutAManifest", function(assert)
		for _, flag in { "--help", "-h" } do
			local result = run(workingDirectory, flag)
			assert.eq(result.exitcode, 0)
			assert.strContains(result.stdout, "Usage: lute pkg publish [--dry-run | --list]")
		end
		local result = process.run({ lutePath, "pkg", "--help" })
		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "publish [--dry-run | --list]")
	end)

	suite:case("rejectsInvalidArgumentsBeforeLoadingAManifest", function(assert)
		for _, arguments in { { "--unknown" }, { "--package", "second" }, { "extra" }, { "--", "extra" } } do
			local result = run(workingDirectory, table.unpack(arguments))
			assert.eq(result.exitcode, 1)
			assert.strContains(result.stderr, "argument")
			assert.strContains(result.stdout, "Usage: lute pkg publish")
		end
	end)

	suite:case("failsWithoutAManifest", function(assert)
		local result = run(workingDirectory, "--dry-run")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "No package manifest found")
	end)

	suite:case("listsTheFilesIncludedInAPublishedPackage", function(assert)
		writeManifest(
			workingDirectory,
			[[return {
	package = {
		name = "example",
		version = "1.0.0",
		content_root = "src",
		files = { "*.luau", "assets/" },
	},
}
]]
		)
		writeFile(path.join(workingDirectory, "src", "init.luau"), 'return "published"\n')
		writeFile(path.join(workingDirectory, "src", "assets", "data.bin"), "data\n")
		writeFile(path.join(workingDirectory, "src", "ignored.txt"), "ignored\n")

		local result = run(workingDirectory, "--list")
		assert.eq(result.exitcode, 0)
		assert.eq(string.gsub(result.stdout, "\r\n", "\n"), "assets/data.bin\ninit.luau\npkg.luau\n")
	end)

	suite:case("validatesExportsBeforeListingBuildingOrUploading", function(assert)
		writeManifest(
			workingDirectory,
			[[return {
	package = {
		name = "example",
		version = "1.0.0",
		exports = {
			Public = "missing",
		},
	},
}
]]
		)

		for _, arguments in { { "--list" }, { "--dry-run" }, {} } do
			local result = run(workingDirectory, table.unpack(arguments))
			assert.eq(result.exitcode, 1)
			assert.strContains(result.stderr, "Export 'Public' must resolve to exactly one published module: missing")
		end
	end)

	suite:case("dryRunBuildsStandaloneArchiveWithoutChangingPackageFiles", function(assert)
		writePackage(workingDirectory, "standalone")
		writeFile(path.join(workingDirectory, "init.luau"), "return 42\n")
		local configPath = path.join(workingDirectory, "pkg.luau")
		local original = fs.readFileToString(configPath)
		local project = manifest.parseFile(path.format(configPath))
		local options: publishArtifact.BuildOptions = {
			contentRoot = project.package.contentRoot,
			files = project.package.files,
		}
		local archive = publishArtifact.build(
			path.format(workingDirectory),
			publishManifest.flattenPackage(project.package, project.registry),
			publishArtifact.collect(path.format(workingDirectory), path.format(configPath), options),
			options
		)

		local result = run(workingDirectory, "--dry-run")
		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, `Built standalone@1.2.3 ({buffer.len(archive)} bytes).`)
		assert.strContains(result.stdout, "Dry run complete. Package was not uploaded.")
		assert.eq(fs.readFileToString(configPath), original)
		assert.eq(#fs.listDirectory(workingDirectory), 2)
	end)

	suite:case("rejectsVirtualPackages", function(assert)
		writeVirtualPackage(nil)

		local result = run(workingDirectory, "--dry-run")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "Cannot publish a virtual package")
	end)

	suite:case("inheritsVirtualManifestDataThroughAConfiguredAlias", function(assert)
		local member = path.join(workingDirectory, "modules", "second")
		writeVirtualRoot(workingDirectory, "./modules/second", "https://fruit.example")
		writeAliasedMember(member, workingDirectory, "./pkg")
		local childPath = path.format(path.join(member, "pkg.luau"))
		local parsed = manifest.parseFile(childPath)
		assert.eq(parsed.registry, "https://fruit.example")
		assert.eq(parsed.package.version, "2.3.4")
		install(workingDirectory)
		local publish = run(member, "--dry-run")
		assert.eq(publish.exitcode, 0, publish.stderr)
		assert.strContains(publish.stdout, "Built second@2.3.4")
		writeManifest(workingDirectory, [[return require("@std/process")]])
		assert.throws(manifest.parseFile, childPath, nil)
		local rejected = run(member, "--dry-run")
		assert.eq(rejected.exitcode, 1)
		assert.strContains(rejected.stderr, "manifest require")
	end)

	suite:case("inheritsFromASiblingVirtualPackage", function(assert)
		local root = path.join(workingDirectory, "fruits")
		local member = path.join(workingDirectory, "second")
		writeVirtualRoot(root, "../second", nil)
		writeAliasedMember(member, member, "../fruits/pkg.luau")
		install(root)
		install(root, "--locked")
		install(member)
		local publish = run(member, "--dry-run")
		assert.eq(publish.exitcode, 0, publish.stderr)
		assert.strContains(publish.stdout, "Built second@2.3.4")
	end)

	suite:case("rejectsInvalidPackageVersionsInDryRun", function(assert)
		writePackage(workingDirectory, "invalid", "1.2")
		local result = run(workingDirectory, "--dry-run")
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "Invalid package version")
	end)

	suite:case("rejectsUnpublishableProductionDependenciesInDryRun", function(assert)
		for _, dependency in
			{
				'{ sourceKind = "path", source = "../local" }',
				'{ sourceKind = "github", source = "owner/repo", rev = "main" }',
				'{ sourceKind = "registry", source = "library", version = "invalid" }',
			}
		do
			writeManifest(
				workingDirectory,
				`return \{ package = \{ name = "invalid", version = "1.0.0", dependencies = \{ library = {dependency} \} \} \}`
			)
			local result = run(workingDirectory, "--dry-run")
			assert.eq(result.exitcode, 1)
			assert.strContains(result.stderr, "version")
		end
	end)

	suite:case("uploadRequiresARegistry", function(assert)
		writePackage(workingDirectory, "standalone")
		local result = run(workingDirectory)
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "No registry configured for publishing")
	end)

	suite:case("uploadsOnlyTheCurrentPackageWithAnEvaluatedManifest", function(assert)
		local requests: { server.ReceivedRequest } = {}
		local instance = server.serve({
			port = 0,
			handler = function(request: server.ReceivedRequest): server.ServerResponse
				table.insert(requests, request)
				return { status = 201, body = "{}" }
			end,
		})
		closeServer = instance.close
		local registryUrl = `http://{instance.hostname}:{instance.port}`
		writeRegistryCredentialProvider(`{instance.hostname}:{instance.port}`, "publish-command-test-token")
		local second = writeVirtualPackage(registryUrl)
		writePackage(path.join(workingDirectory, "library"), "vendor/library")
		writeFile(path.join(second, "src", "init.luau"), "return 42\n")
		writeFile(path.join(second, "pkg.lock.luau"), "return {}\n")
		writeFile(path.join(workingDirectory, "sibling.luau"), "return 0\n")
		local original = fs.readFileToString(path.join(second, "pkg.luau"))

		local dryRun = run(second, "--dry-run")
		assert.eq(dryRun.exitcode, 0)
		assert.eq(#requests, 0)

		local result = run(second)
		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "Published second@2.3.4.")
		assert.eq(#requests, 1)
		local request = requests[1]
		assert.eq(request.method, "POST")
		assert.eq(request.path, "/api/v1/publish")
		assert.eq(request.headers["content-type"], "application/zip")
		assert.eq(request.headers["authorization"], "Bearer publish-command-test-token")

		local reader = unzip.load(buffer.fromstring(request.body))
		assert.eq(reader:getStats().fileCount, 3)
		assert.eq(readEntry(reader, "src/init.luau"), "return 42\n")
		assert.eq(readEntry(reader, "pkg.lock.luau"), "return {}\n")
		assert.eq(reader:findEntry("pkg.luau.orig"), nil)
		local generatedPath = path.join(workingDirectory, "generated.luau")
		writeFile(generatedPath, readEntry(reader, "pkg.luau"))
		local generated = manifest.parseFile(path.format(generatedPath))
		local package = generated.package :: manifest.PackageManifest
		assert.eq(package.name, "second")
		assert.eq(package.version, "2.3.4")
		assert.eq(package.dependencies.alias.sourceKind, "registry")
		assert.eq(package.dependencies.alias.source, "vendor/library")
		assert.eq(package.dependencies.alias.version, "^1.0.0")
		assert.eq(next(package.devDependencies), nil)
		assert.eq(generated.registry, registryUrl)
		assert.eq(fs.readFileToString(path.join(second, "pkg.luau")), original)
	end)

	suite:case("reportsUploadFailureWithoutPrintingSuccess", function(assert)
		local instance = server.serve({
			port = 0,
			handler = function(): server.ServerResponse
				return { status = 409, body = "duplicate version" }
			end,
		})
		closeServer = instance.close
		writeManifest(
			workingDirectory,
			`return \{ package = \{ name = "duplicate", version = "1.0.0" \}, registry = "http://{instance.hostname}:{instance.port}" \}`
		)
		local result = run(workingDirectory)
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "Package version already exists")
		assert.eq(string.find(result.stdout, "Published", 1, true), nil)
	end)
end)

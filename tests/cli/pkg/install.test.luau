local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local test = require("@std/test")
local server = require("@lute/net/server")
local lockfile = require("@commands/pkg/loom-core/src/lockfile")
local store = require("@commands/pkg/loom-core/src/store")
local zipWriter = require("@commands/pkg/loom-core/src/zipwriter")

local temporaryDirectory = system.tmpdir()
local workingDirectory = path.join(temporaryDirectory, "lute-pkg")
local lutePath = path.format(process.execPath())

local function writeConfig(dir: path.Path, name: string, deps: string, registryUrl: string?, devDeps: string?)
	local registrySection = if registryUrl then `\n\tregistry = "{registryUrl}",` else ""
	local devDependenciesSection = if devDeps then `\n\t\tdevDependencies = \{{devDeps}\n\t\t},` else ""
	fs.writeStringToFile(
		path.join(dir, "pkg.luau"),
		`return \{\n\tpackage = \{\n\t\tname = "{name}",\n\t\tversion = "0.0.0",\n\t\tdependencies = \{{deps}\n\t\t},{devDependenciesSection}\n\t},{registrySection}\n}\n`
	)
end

local function run(cwd: path.Path, args: { string }?): { exitcode: number, stdout: string, stderr: string }
	local command = { lutePath, "pkg", "install" }
	for _, arg in args or {} do
		table.insert(command, arg)
	end
	return process.run(command, { cwd = path.format(cwd) })
end

local function runWithEnv(
	cwd: path.Path,
	env: { [string]: string },
	args: { string }?
): { exitcode: number, stdout: string, stderr: string }
	local command = { lutePath, "pkg", "install" }
	for _, arg in args or {} do
		table.insert(command, arg)
	end
	return process.run(command, { cwd = path.format(cwd), env = env })
end

local archive = buffer.tostring(zipWriter.write({
	{ name = "src/init.luau", contents = buffer.fromstring("return 'citrus'\\n") },
	{
		name = "pkg.luau",
		contents = buffer.fromstring([[return {
	package = {
		name = "citrus",
		version = "1.0.0",
	},
}
]]),
	},
}))

test.suite("LutePkgInstall", function(suite)
	suite:beforeEach(function()
		if fs.exists(workingDirectory) then
			fs.removeDirectory(workingDirectory, { recursive = true })
		end
		fs.createDirectory(workingDirectory)
	end)

	suite:case("failsWithoutManifest", function(assert)
		local result = run(workingDirectory)

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "Manifest file not found")
	end)

	suite:case("succeedsWithNoDependencies", function(assert)
		writeConfig(workingDirectory, "root", "")

		local result = run(workingDirectory)

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "Resolved 0 package(s).")
	end)

	suite:case("writesLockfile", function(assert)
		writeConfig(workingDirectory, "root", "")

		run(workingDirectory)

		assert.that(fs.exists(path.join(workingDirectory, "pkg.lock.luau")))
	end)

	suite:case("installsSinglePathDependency", function(assert)
		local libDir = path.join(workingDirectory, "lib")
		fs.createDirectory(libDir)
		writeConfig(libDir, "lib", "")
		writeConfig(
			workingDirectory,
			"root",
			[[

			lib = {
				sourceKind = "path",
				source = "./lib",
			},]]
		)

		local result = run(workingDirectory)

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "Resolved 1 package(s).")
		assert.strContains(result.stdout, "lib (path, 0 dep(s))")
	end)

	suite:case("installsMultiplePathDependencies", function(assert)
		for _, name in { "a", "b" } do
			local dir = path.join(workingDirectory, name)
			fs.createDirectory(dir)
			writeConfig(dir, name, "")
		end
		writeConfig(
			workingDirectory,
			"root",
			[[

			a = {
				sourceKind = "path",
				source = "./a",
			},
			b = {
				sourceKind = "path",
				source = "./b",
			},]]
		)

		local result = run(workingDirectory)

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "Resolved 2 package(s).")
	end)

	suite:case("installsTransitivePathDependencies", function(assert)
		local libsDir = path.join(workingDirectory, "libs")
		fs.createDirectory(libsDir)

		local aDir = path.join(libsDir, "a")
		local bDir = path.join(libsDir, "b")
		fs.createDirectory(aDir)
		fs.createDirectory(bDir)

		writeConfig(bDir, "b", "")
		writeConfig(
			aDir,
			"a",
			[[

			b = {
				sourceKind = "path",
				source = "../b",
			},]]
		)
		writeConfig(
			workingDirectory,
			"root",
			[[

			a = {
				sourceKind = "path",
				source = "./libs/a",
			},]]
		)

		local result = run(workingDirectory)

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "Resolved 1 package(s).")
		assert.strContains(result.stdout, "a (path, 1 dep(s))")

		local lockfile = fs.readFileToString(path.join(workingDirectory, "pkg.lock.luau"))
		assert.strContains(lockfile, '"a"')
		assert.strContains(lockfile, '"b"')
	end)

	suite:case("lockfileRecordsSourceKindAndInstallPath", function(assert)
		local libDir = path.join(workingDirectory, "lib")
		fs.createDirectory(libDir)
		writeConfig(libDir, "lib", "")
		writeConfig(
			workingDirectory,
			"root",
			[[

			lib = {
				sourceKind = "path",
				source = "./lib",
			},]]
		)

		run(workingDirectory)

		local lockfile = fs.readFileToString(path.join(workingDirectory, "pkg.lock.luau"))
		assert.strContains(lockfile, "version = 5")
		assert.strContains(lockfile, '"path"')
		assert.strContains(lockfile, "installPath")
	end)

	suite:case("failsWhenPathDependencyMissing", function(assert)
		writeConfig(
			workingDirectory,
			"root",
			[[

			missing = {
				sourceKind = "path",
				source = "./does-not-exist",
			},]]
		)

		local result = run(workingDirectory)

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "does-not-exist")
	end)

	suite:case("reinstallIsIdempotent", function(assert)
		local libDir = path.join(workingDirectory, "lib")
		fs.createDirectory(libDir)
		writeConfig(libDir, "lib", "")
		writeConfig(
			workingDirectory,
			"root",
			[[

			lib = {
				sourceKind = "path",
				source = "./lib",
			},]]
		)

		local r1 = run(workingDirectory)
		local r2 = run(workingDirectory)

		assert.eq(r1.exitcode, 0)
		assert.eq(r2.exitcode, 0)
	end)

	suite:case("excludeDevFlagSkipsRootDevDependencies", function(assert)
		local devDir = path.join(workingDirectory, "dev")
		fs.createDirectory(devDir)
		writeConfig(devDir, "dev", "")
		writeConfig(
			workingDirectory,
			"root",
			"",
			nil,
			[[

			dev = {
				sourceKind = "path",
				source = "./dev",
			},]]
		)

		local result = run(workingDirectory, { "--exclude-dev" })

		assert.eq(result.exitcode, 0)
		assert.strContains(result.stdout, "Resolved 0 package(s).")
	end)

	suite:case("lockedFlagRejectsAStaleLockfile", function(assert)
		writeConfig(workingDirectory, "root", "")
		assert.eq(run(workingDirectory).exitcode, 0)

		local libDir = path.join(workingDirectory, "lib")
		fs.createDirectory(libDir)
		writeConfig(libDir, "lib", "")
		writeConfig(
			workingDirectory,
			"root",
			[[

			lib = {
				sourceKind = "path",
				source = "./lib",
			},]]
		)

		local result = run(workingDirectory, { "--locked" })

		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "--locked: lockfile does not satisfy manifest (new dependency: lib)")
	end)

	suite:case("materializesMissingGitHubArtifactBeforeValidatingLockedExports", function(assert)
		local source = "https://github.com"
		local rev = "missing-artifact"
		local key = `github@{rev}`
		writeConfig(
			workingDirectory,
			"root",
			[[

			github = {
				sourceKind = "github",
				source = "https://github.com",
				rev = "missing-artifact",
			},]]
		)
		fs.writeStringToFile(
			path.join(workingDirectory, "pkg.lock.luau"),
			table.concat({
				"return {\n",
				"\tversion = 5,\n",
				"\tpackages = {\n",
				`\t\t["{key}"] = \{\n`,
				'\t\t\tname = "github",\n',
				`\t\t\trev = "{rev}",\n`,
				`\t\t\tsource = "{source}",\n`,
				'\t\t\tsourceKind = "github",\n',
				`\t\t\tinstallPath = "{store.getGitHubInstallPath(source, rev, nil)}",\n`,
				"\t\t\tdependencies = {},\n",
				'\t\t\texports = { Public = "implementation" },\n',
				"\t\t},\n",
				"\t},\n",
				"\tdependencies = {\n",
				`\t\tgithub = "{key}",\n`,
				"\t},\n",
				"}\n",
			})
		)

		local homeDirectory = path.join(workingDirectory, "home")
		fs.createDirectory(homeDirectory)
		local env = setmetatable({
			HOME = path.format(homeDirectory),
			USERPROFILE = path.format(homeDirectory),
		}, { __index = process.env })

		-- This source is deliberately not a valid GitHub repository URL. A successful
		-- install would mean the reused-lockfile path skipped restoring the GitHub artifact.
		local result = runWithEnv(workingDirectory, env, { "--locked" })
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "Unsupported GitHub source URL")
	end)

	suite:case("installsRegistryArchiveIntoQualifiedStoreAndSkipsExistingPackage", function(assert)
		local indexRequests = 0
		local contentUrlRequests = 0
		local archiveRequests = 0
		local instance: any
		instance = server.serve({
			port = 0,
			handler = function(req: server.ReceivedRequest): server.ServerResponse
				if req.path == "/api/v1/package-index/citrus" then
					indexRequests += 1
					return {
						status = 200,
						body = '[{"name":"citrus","version":"1.0.0","yanked":false,"dependencies":[]}]',
					}
				elseif req.path == "/api/v1/package-content-url/citrus/1.0.0" then
					contentUrlRequests += 1
					return {
						status = 200,
						body = `\{"contentUrl":"http://{instance.hostname}:{instance.port}/archive"\}`,
					}
				elseif req.path == "/archive" then
					archiveRequests += 1
					return { status = 200, body = archive }
				end

				return { status = 404, body = "not found" }
			end,
		})

		local registryUrl = `http://{instance.hostname}:{instance.port}`
		writeConfig(
			workingDirectory,
			"root",
			[[

			citrus = {
				sourceKind = "registry",
				source = "citrus",
				version = "^1.0.0",
			},]],
			registryUrl
		)

		local homeDirectory = path.join(workingDirectory, "home")
		fs.createDirectory(homeDirectory)
		local env = setmetatable({
			HOME = path.format(homeDirectory),
			USERPROFILE = path.format(homeDirectory),
		}, { __index = process.env })

		local first = runWithEnv(workingDirectory, env)
		assert.eq(first.exitcode, 0)

		local storeKey = store.qualifyRegistryKey("citrus@1.0.0", registryUrl)
		local installedFile = path.join(homeDirectory, ".loom", "store", storeKey, "src", "init.luau")
		assert.that(fs.exists(installedFile))
		assert.eq(indexRequests, 1)
		assert.eq(contentUrlRequests, 1)
		assert.eq(archiveRequests, 1)

		local second = runWithEnv(workingDirectory, env)
		assert.eq(second.exitcode, 0)
		assert.eq(indexRequests, 1)
		assert.eq(contentUrlRequests, 1)
		assert.eq(archiveRequests, 1)

		instance.close()
	end)

	suite:case("recordsRegistryArtifactExportsAndVerifiesThemWhenLocked", function(assert)
		local exportArchive = buffer.tostring(zipWriter.write({
			{ name = "impl.luau", contents = buffer.fromstring("return 'implementation'\\n") },
			{
				name = "pkg.luau",
				contents = buffer.fromstring([[return {
	package = {
		name = "citrus",
		version = "1.0.0",
		exports = {
			Public = "impl",
		},
	},
}
]]),
			},
		}))
		local instance: any
		instance = server.serve({
			port = 0,
			handler = function(req: server.ReceivedRequest): server.ServerResponse
				if req.path == "/api/v1/package-index/citrus" then
					return {
						status = 200,
						body = '[{"name":"citrus","version":"1.0.0","yanked":false,"dependencies":[]}]',
					}
				elseif req.path == "/api/v1/package-content-url/citrus/1.0.0" then
					return {
						status = 200,
						body = `\{"contentUrl":"http://{instance.hostname}:{instance.port}/archive"\}`,
					}
				elseif req.path == "/archive" then
					return { status = 200, body = exportArchive }
				end
				return { status = 404, body = "not found" }
			end,
		})

		local registryUrl = `http://{instance.hostname}:{instance.port}`
		writeConfig(
			workingDirectory,
			"root",
			[[

			citrus = {
				sourceKind = "registry",
				source = "citrus",
				version = "^1.0.0",
			},]],
			registryUrl
		)
		local homeDirectory = path.join(workingDirectory, "home")
		fs.createDirectory(homeDirectory)
		local env = setmetatable({
			HOME = path.format(homeDirectory),
			USERPROFILE = path.format(homeDirectory),
		}, { __index = process.env })

		assert.eq(runWithEnv(workingDirectory, env).exitcode, 0)
		local parsedLock = lockfile.parseFile(path.format(path.join(workingDirectory, "pkg.lock.luau")))
		assert.eq(parsedLock.packages["citrus@1.0.0"].exports, { Public = "impl" })
		assert.eq(runWithEnv(workingDirectory, env, { "--locked" }).exitcode, 0)

		local storeKey = store.qualifyRegistryKey("citrus@1.0.0", registryUrl)
		fs.writeStringToFile(
			path.join(homeDirectory, ".loom", "store", storeKey, "pkg.luau"),
			[[return { package = { name = "citrus", version = "1.0.0", exports = { Public = "changed" } } }]]
		)
		fs.writeStringToFile(path.join(homeDirectory, ".loom", "store", storeKey, "changed.luau"), "return 'changed'\n")
		local mismatch = runWithEnv(workingDirectory, env, { "--locked" })
		assert.eq(mismatch.exitcode, 1)
		assert.strContains(mismatch.stderr, "exports in registry package 'citrus' do not match")
		instance.close()
	end)

	suite:case("recordsRegistryExportsWithoutValidatingTheirTargets", function(assert)
		local exportArchive = buffer.tostring(zipWriter.write({
			{
				name = "pkg.luau",
				contents = buffer.fromstring([[return {
	package = {
		name = "citrus",
		version = "1.0.0",
		exports = {
			Public = "pkg",
		},
	},
}
]]),
			},
		}))
		local instance: any
		instance = server.serve({
			port = 0,
			handler = function(req: server.ReceivedRequest): server.ServerResponse
				if req.path == "/api/v1/package-index/citrus" then
					return {
						status = 200,
						body = '[{"name":"citrus","version":"1.0.0","yanked":false,"dependencies":[]}]',
					}
				elseif req.path == "/api/v1/package-content-url/citrus/1.0.0" then
					return {
						status = 200,
						body = `\{"contentUrl":"http://{instance.hostname}:{instance.port}/archive"\}`,
					}
				elseif req.path == "/archive" then
					return { status = 200, body = exportArchive }
				end
				return { status = 404, body = "not found" }
			end,
		})

		local registryUrl = `http://{instance.hostname}:{instance.port}`
		writeConfig(
			workingDirectory,
			"root",
			[[

			citrus = {
				sourceKind = "registry",
				source = "citrus",
				version = "^1.0.0",
			},]],
			registryUrl
		)
		local homeDirectory = path.join(workingDirectory, "home")
		fs.createDirectory(homeDirectory)
		local env = setmetatable({
			HOME = path.format(homeDirectory),
			USERPROFILE = path.format(homeDirectory),
		}, { __index = process.env })

		local result = runWithEnv(workingDirectory, env)
		instance.close()

		assert.eq(result.exitcode, 0)
		local parsedLock = lockfile.parseFile(path.format(path.join(workingDirectory, "pkg.lock.luau")))
		assert.eq(parsedLock.packages["citrus@1.0.0"].exports, { Public = "pkg" })
	end)

	suite:case("recordsGitHubExportsWithoutValidatingTheirTargets", function(assert)
		local source = "https://github.com/owner/fruits"
		local rev = "v1.0.0"
		local homeDirectory = path.join(workingDirectory, "home")
		local checkout = path.join(homeDirectory, ".loom", "store", store.getGitHubCheckoutKey(source, rev))
		fs.createDirectory(path.join(checkout, "modules", "apple", "src"), { makeParents = true })
		fs.writeStringToFile(path.join(checkout, "pkg.luau"), "return { package = {} }\n")
		fs.writeStringToFile(
			path.join(checkout, "modules", "apple", "pkg.luau"),
			[[return { package = {
	name = "apple",
	version = "1.0.0",
	content_root = "src",
	exports = { Public = "missing" },
} }]]
		)
		writeConfig(
			workingDirectory,
			"root",
			string.format(
				[[apple = {
				sourceKind = "github",
				source = %q,
				rev = %q,
				target = "modules/apple",
			},]],
				source,
				rev
			)
		)
		local env = setmetatable({
			HOME = path.format(homeDirectory),
			USERPROFILE = path.format(homeDirectory),
		}, { __index = process.env })

		local result = runWithEnv(workingDirectory, env)

		assert.eq(result.exitcode, 0)
		local parsedLock = lockfile.parseFile(path.format(path.join(workingDirectory, "pkg.lock.luau")))
		assert.eq(parsedLock.packages["apple@v1.0.0"].exports, { Public = "missing" })
	end)
end)

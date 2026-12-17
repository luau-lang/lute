local fs = require("@std/fs")
local path = require("@std/path")
local process = require("@std/process")
local system = require("@std/system")
local test = require("@std/test")
local server = require("@lute/net/server")
local store = require("@commands/pkg/loom-core/src/store")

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
	env: { [string]: string }
): { exitcode: number, stdout: string, stderr: string }
	return process.run({ lutePath, "pkg", "install" }, { cwd = path.format(cwd), env = env })
end

local function decodeBase64(encoded: string): string
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	local output = {}
	local value = 0
	local bits = 0

	for index = 1, #encoded do
		local character = string.sub(encoded, index, index)
		if character == "=" then
			break
		end

		local alphabetIndex = string.find(alphabet, character, 1, true)
		assert(alphabetIndex ~= nil, `Invalid base64 character: {character}`)
		value = bit32.bor(bit32.lshift(value, 6), alphabetIndex - 1)
		bits += 6

		while bits >= 8 do
			bits -= 8
			table.insert(output, string.char(bit32.band(bit32.rshift(value, bits), 0xff)))
		end
	end

	return table.concat(output)
end

local archive = decodeBase64(
	"UEsDBAoAAAAAAEGBNV0AAAAAAAAAAAAAAAAEABwAc3JjL1VUCQADSrmxakq5sWp1eAsAAQT1AQAABBQAAABQSwMECgAAAAAAQYE1XQAAAAAAAAAAAAAAAA0AHABzcmMvaW5pdC5sdWF1VVQJAANKubFqSrmxanV4CwABBPUBAAAEFAAAAFBLAQIeAwoAAAAAAEGBNV0AAAAAAAAAAAAAAAAEABgAAAAAAAAAEADtQQAAAABzcmMvVVQFAANKubFqdXgLAAEE9QEAAAQUAAAAUEsBAh4DCgAAAAAAQYE1XQAAAAAAAAAAAAAAAA0AGAAAAAAAAAAAAKSBPgAAAHNyYy9pbml0Lmx1YXVVVAUAA0q5sWp1eAsAAQT1AQAABBQAAABQSwUGAAAAAAIAAgCdAAAAhQAAAAAA"
)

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

	suite:case("rejectsSymlinkedPathPackageManifest", function(assert)
		local dependency = path.join(workingDirectory, "dependency")
		fs.createDirectory(dependency)
		fs.writeStringToFile(
			path.join(dependency, "manifest.luau"),
			[[return { package = { name = 'dependency', version = '1.0.0' } }]]
		)
		fs.symbolicLink("manifest.luau", path.join(dependency, "pkg.luau"))
		writeConfig(workingDirectory, "root", [[dependency = { sourceKind = 'path', source = './dependency' }]])

		local result = run(workingDirectory)
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "non-symlink")
	end)

	suite:case("usesCheckoutScopeRegardlessOfTheImportingManifest", function(assert)
		local home = path.join(workingDirectory, "home")
		local storeDirectory = path.join(home, ".loom", "store")
		local key = store.getGitHubCheckoutKey("example/shared", "revision")
		local checkout = path.join(storeDirectory, key)
		local member = path.join(checkout, "member")
		fs.createDirectory(member, { makeParents = true })
		fs.writeStringToFile(
			path.join(storeDirectory, ".config.luau"),
			[[return { luau = { aliases = { version = './missing/pkg' } } }]]
		)
		fs.writeStringToFile(path.join(member, "pkg.luau"), [[return require('@version')]])
		fs.writeStringToFile(path.join(checkout, "pkg.luau"), [[return require('./member/pkg')]])
		local env = { HOME = path.format(home), USERPROFILE = path.format(home) }
		local root = path.join(workingDirectory, "pkg.luau")
		local localPackage = path.join(workingDirectory, "local")
		fs.createDirectory(localPackage)
		fs.writeStringToFile(path.join(localPackage, "pkg.luau"), `return require('../home/.loom/store/{key}/pkg')`)
		local roots = {
			[[return { package = { dependencies = { shared = { sourceKind = 'github', source = 'example/shared', rev = 'revision' } } } }]],
			`return require('./home/.loom/store/{key}/pkg')`,
			[[return { package = { dependencies = { shared = { sourceKind = 'path', source = './local' } } } }]],
		}
		for _, source in roots do
			fs.writeStringToFile(root, source)
			local result = runWithEnv(workingDirectory, env)
			assert.eq(result.exitcode, 1)
			assert.strContains(result.stderr, "manifest require: @version is not a valid alias")
		end

		local versions = path.join(checkout, "versions")
		fs.createDirectory(versions)
		writeConfig(versions, "shared", "")
		fs.writeStringToFile(
			path.join(checkout, ".config.luau"),
			[[return { luau = { aliases = { version = './versions/pkg' } } }]]
		)
		for _, source in roots do
			fs.writeStringToFile(root, source)
			local result = runWithEnv(workingDirectory, env)
			assert.eq(result.exitcode, 0, result.stderr)
		end

		local linkedMember = path.join(checkout, "linked-member")
		fs.createDirectory(linkedMember)
		fs.symbolicLink("../versions/pkg.luau", path.join(linkedMember, "pkg.luau"))
		fs.writeStringToFile(root, `return require('./home/.loom/store/{key}/linked-member/pkg')`)
		local result = runWithEnv(workingDirectory, env)
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "non-symlink")
	end)

	suite:case("checksGitMemberImportsAfterALocalManifestCachedTheTarget", function(assert)
		local home = path.join(workingDirectory, "home")
		local storeDirectory = path.join(home, ".loom", "store")
		local key = store.getGitHubCheckoutKey("example/fruits", "revision")
		local member = path.join(storeDirectory, key, "member")
		local shared = path.join(storeDirectory, "shared")
		fs.createDirectory(member, { makeParents = true })
		fs.createDirectory(shared)
		writeConfig(shared, "shared", "")
		fs.writeStringToFile(path.join(member, "pkg.luau"), [[return require('../../shared/pkg')]])
		fs.writeStringToFile(
			path.join(workingDirectory, "pkg.luau"),
			`assert(require('./home/.loom/store/shared/pkg').package.name == 'shared')\nreturn require('./home/.loom/store/{key}/member/pkg')`
		)

		local result = runWithEnv(workingDirectory, { HOME = path.format(home), USERPROFILE = path.format(home) })
		assert.eq(result.exitcode, 1)
		assert.strContains(result.stderr, "manifest outside checkout")
	end)

	suite:case("writesLockfile", function(assert)
		writeConfig(workingDirectory, "root", "")

		run(workingDirectory)

		assert.that(fs.exists(path.join(workingDirectory, "pkg.lock.luau")))
	end)

	local lockfileCommands: { [string]: { string } } = {
		install = { "install" },
		lockedInstall = { "install", "--locked" },
		run = { "run", "entry.luau" },
	}
	for name, args in lockfileCommands do
		suite:case(`{name}ReadsLockfilesAsData`, function(assert)
			writeConfig(workingDirectory, "root", "")
			fs.writeStringToFile(path.join(workingDirectory, "entry.luau"), 'print("entry ran")')
			local lockPath = path.join(workingDirectory, "pkg.lock.luau")
			local command = { lutePath, "pkg", table.unpack(args) }
			local options: process.ProcessRunOptions = { cwd = path.format(workingDirectory) }
			local literal = [[return {
	version = 5, -- lockfile version
	dependencies = {}, ["\x70ackages"] = {},
	extra = { ["a\"b@1.0"] = "a\\b", },
}]]
			fs.writeStringToFile(lockPath, literal)
			local success = process.run(command, options)
			assert.eq(success.exitcode, 0, success.stderr)

			local invalidLockfiles = {
				string.gsub(literal, "version = 5", "version = 2 + 3"),
				string.gsub(literal, "extra = {", "extra = { [string.lower('X')] = true,"),
				string.gsub(literal, "extra = {", "extra = { nested = { value = tostring(5) },"),
				'print("lockfile ran")\n' .. literal,
				"#!lute\n" .. literal,
				literal .. ", {}",
				literal .. "\nreturn {}",
				literal .. "\0trailing bytes",
			}
			for _, invalid in invalidLockfiles do
				fs.writeStringToFile(lockPath, invalid)
				local result = process.run(command, options)
				assert.eq(result.exitcode, 1)
				assert.strContains(result.stderr, "Invalid lockfile")
				assert.strContains(result.stderr, "pkg.lock.luau")
				assert.strContains(result.stderr, "line ")
				assert.strNotContains(result.stdout, "lockfile ran")
				assert.strNotContains(result.stdout, "entry ran")
				assert.eq(fs.readFileToString(lockPath), invalid)
			end
		end)
	end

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

	suite:case("restoresMissingGitHubArtifactFromReusedLockfile", function(assert)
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
		local result = runWithEnv(workingDirectory, env)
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
end)

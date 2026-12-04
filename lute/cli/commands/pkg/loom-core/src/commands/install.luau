local cli = require("@batteries/cli")
local fs = require("@std/fs")
local github = require("../github")
local lockfile = require("../lockfile")
local manifest = require("../manifest")
local registry = require("../registry")
local resolution = require("../resolution")
local path = require("@std/path")
local process = require("@std/process")
local store = require("../store")
local vendor = require("../vendor")

local function printDiagnostics(lock: lockfile.Lockfile, includeDev: boolean)
	local devDependencies = if includeDev then lock.devDependencies or {} else {}
	local depCount = 0
	local devCount = 0
	for _ in lock.dependencies do
		depCount += 1
	end
	for _ in devDependencies do
		devCount += 1
	end

	if devCount > 0 then
		print(`Resolved {depCount + devCount} package(s) ({devCount} dev).`)
	else
		print(`Resolved {depCount} package(s).`)
	end

	local function printRoot(key: string, suffix: string)
		local transitive = 0
		local pkg = lock.packages[key]
		if pkg then
			for _ in pkg.dependencies do
				transitive += 1
			end
		end
		print(`  {key} ({pkg.sourceKind}, {transitive} dep(s)){suffix}`)
	end

	for _, key in lock.dependencies do
		printRoot(key, "")
	end
	for _, key in devDependencies do
		printRoot(key, " [dev]")
	end
end

local function install(...: string)
	local args = cli.parser()
	args:add("exclude-dev", "flag", { help = "Skip dev dependencies" })
	args:add("locked", "flag", { help = "Error if lockfile doesn't match manifest (CI mode)" })
	args:add("vendor", "flag", { help = "Copy locked packages into ./.lpm next to the lockfile" })

	local valid, err = pcall(cli.parse, args, { ... })
	if not valid then
		print(err)
		print(args:help())
		error(err)
	end

	local excludeDev = args:has("exclude-dev")
	local locked = args:has("locked")
	local shouldVendor = args:has("vendor")
	local rootDirectory = path.format(process.cwd())
	local lock = resolution.resolve(rootDirectory, nil, {
		excludeDev = excludeDev,
		locked = locked,
		deferWrite = true,
	})
	local reachablePackages = lockfile.getReachablePackageKeys(lock, not excludeDev)
	local exportUpdates: { [string]: lockfile.ExportsUpdate } = {}

	for key, pkg in lock.packages do
		if not reachablePackages[key] then
			continue
		end

		if pkg.sourceKind == "registry" and pkg.rev then
			store.ensureStoreDirectory()
			local registryUrl = pkg.registry
			assert(registryUrl ~= nil, `No registry URL for package '{pkg.name}'`)
			local storeKey = store.qualifyRegistryKey(key, registryUrl)
			if not store.hasPackage(storeKey) then
				registry.installPackage(registryUrl, pkg.source, pkg.rev, store.getPackagePath(storeKey))
			end
			local installedManifestPath = path.join(store.getPackagePath(storeKey), "pkg.luau")
			assert(
				fs.exists(installedManifestPath) and fs.type(installedManifestPath) == "file",
				`Registry package '{pkg.name}' is missing its generated pkg.luau manifest`
			)
			local installedManifest = manifest.parseFile(path.format(installedManifestPath))
			assert(
				installedManifest.package.name ~= nil,
				`Registry package '{pkg.name}' has a virtual generated manifest`
			)
			local installedExports = installedManifest.package.exports
			if locked then
				assert(
					manifest.exportsEqual(pkg.exports, installedExports),
					`--locked: exports in registry package '{pkg.name}' do not match pkg.lock.luau. Run \`lute pkg install\` to update.`
				)
			else
				exportUpdates[key] = { exports = installedExports }
			end
		elseif pkg.sourceKind == "github" then
			local rev = assert(pkg.rev, `No GitHub revision for package '{pkg.name}'`)
			store.ensureStoreDirectory()
			local storeKey = store.getGitHubCheckoutKey(pkg.source, rev)
			if not store.hasPackage(storeKey) then
				github.installPackage(pkg.source, rev, store.getPackagePath(storeKey))
			end
		end
	end

	if locked then
		local rootManifestPath = path.format(path.join(rootDirectory, "pkg.luau"))
		local satisfied, reason =
			lockfile.satisfiesManifest(lock, manifest.parseFile(rootManifestPath), rootDirectory, excludeDev)
		if not satisfied then
			error(`--locked: lockfile does not satisfy manifest ({reason}). Run \`lute pkg install\` to update.`)
		end
	end

	if not locked then
		local sourceExports, sourceExportsReason = lockfile.getSourceExportsUpdates(lock, rootDirectory)
		assert(sourceExports ~= nil, sourceExportsReason)
		for key, update in sourceExports do
			exportUpdates[key] = update
		end
		lock = lockfile.withExports(lock, exportUpdates)
		lockfile.writeFile(path.format(path.join(rootDirectory, "pkg.lock.luau")), lock)
	end

	printDiagnostics(lock, not excludeDev)

	if shouldVendor then
		local result = vendor.vendor(rootDirectory, lock, not excludeDev)
		local summary = `Vendored {result.packageCount} package(s) into {vendor.VENDOR_DIRECTORY}`
		if result.pathPackageCount > 0 then
			summary ..= `; {result.pathPackageCount} path package(s) stay in place`
		end
		print(`{summary}.`)
	end
end

return install

local fs = require("@std/fs")
local github = require("./github")
local manifest = require("./manifest")
local path = require("@std/path")
local semver = require("./semver")
local store = require("./store")

local function validatePackageVersion(version: string): semver.Version
	local parsed = semver.tryParse(version)
	assert(parsed ~= nil, `Invalid package version: '{version}'`)
	return parsed
end

local function validateDependencyVersionConstraint(version: string): semver.Constraint
	local ok, constraint = pcall(semver.parseConstraint, version)
	assert(ok, `Invalid dependency version constraint: '{version}'`)
	return constraint :: semver.Constraint
end

local function quote(value: string): string
	return string.format("%q", value)
end

local function formatKey(key: string): string
	return `[{quote(key)}]`
end

-- only sorted to maintain a reproducible zip
local function sortedMetadataKeys(metadata: { [any]: any }): { string | number }
	local keys: { string | number } = {}
	for key in metadata do
		local keyType = typeof(key)
		assert(keyType == "string" or keyType == "number", "Package metadata table keys must be strings or numbers")
		table.insert(keys, key :: string | number)
	end
	table.sort(keys, function(a: string | number, b: string | number): boolean
		local aType = typeof(a)
		local bType = typeof(b)
		if aType ~= bType then
			return aType == "number"
		end
		if aType == "number" then
			return (a :: number) < (b :: number)
		end
		return (a :: string) < (b :: string)
	end)
	return keys
end

local function formatMetadataKey(key: string | number): string
	if typeof(key) == "string" then
		return formatKey(key)
	end
	return `[{tostring(key)}]`
end

local function serializeMetadataValue(value: any, indent: string, visited: { [any]: boolean }): string
	local valueType = typeof(value)
	if valueType == "string" then
		return quote(value)
	elseif valueType == "number" or valueType == "boolean" then
		return tostring(value)
	elseif valueType == "table" then
		assert(not visited[value], "Package metadata must not contain cyclic tables")
		visited[value] = true
		local lines = { "{" }
		for _, key in sortedMetadataKeys(value) do
			local serialized = serializeMetadataValue(value[key], indent .. "\t", visited)
			table.insert(lines, `{indent}\t{formatMetadataKey(key)} = {serialized},`)
		end
		visited[value] = nil
		table.insert(lines, indent .. "}")
		return table.concat(lines, "\n")
	end
	error(`Package metadata values must be strings, numbers, booleans, or tables; got {valueType}`)
end

local function sortedDependencyAliases(dependencies: { [string]: manifest.DependencySpec }): { string }
	local aliases: { string } = {}
	for alias in dependencies do
		table.insert(aliases, alias)
	end
	table.sort(aliases)
	return aliases
end

local function appendExports(lines: { string }, exports: manifest.Exports)
	local names: { string } = {}
	for name in exports do
		table.insert(names, name)
	end
	table.sort(names)
	table.insert(lines, "\t\texports = {")
	for _, name in names do
		table.insert(lines, `\t\t\t{formatKey(name)} = {quote(exports[name])},`)
	end
	table.insert(lines, "\t\t},")
end

local function appendRegistryDependency(
	lines: { string },
	indent: string,
	alias: string,
	dependency: manifest.RegistryDependencySpec
)
	table.insert(lines, `{indent}{formatKey(alias)} = \{`)
	table.insert(lines, `{indent}\tsourceKind = "registry",`)
	table.insert(lines, `{indent}\tsource = {quote(dependency.source)},`)
	table.insert(lines, `{indent}\tversion = {quote(dependency.version)},`)
	table.insert(lines, `{indent}\},`)
end

local function getSourcePackageDirectory(
	dependency: manifest.PathDependencySpec | manifest.GitHubDependencySpec
): (string, string?)
	if dependency.sourceKind == "path" then
		return dependency.directory, nil
	end

	store.ensureStoreDirectory()
	local key = store.getGitHubCheckoutKey(dependency.source, dependency.rev)
	local checkoutDirectory = store.getPackagePath(key)
	if not store.hasPackage(key) then
		github.installPackage(dependency.source, dependency.rev, checkoutDirectory)
	end

	if dependency.target == nil then
		return checkoutDirectory, checkoutDirectory
	end

	return path.format(path.resolve(checkoutDirectory, dependency.target)), checkoutDirectory
end

local function getSourcePackageName(
	alias: string,
	dependency: manifest.PathDependencySpec | manifest.GitHubDependencySpec
): string
	local directory, checkoutDirectory = getSourcePackageDirectory(dependency)
	local manifestPath = path.format(path.join(directory, "pkg.luau"))
	assert(fs.exists(manifestPath), `Cannot publish dependency '{alias}': package manifest not found: {manifestPath}`)

	local sourceManifest = manifest.parseFile(manifestPath, checkoutDirectory)
	assert(sourceManifest.package.name ~= nil, `Cannot publish dependency '{alias}': target package must have a name`)
	return sourceManifest.package.name
end

local function appendDependencies(
	lines: { string },
	dependencies: { [string]: manifest.DependencySpec },
	indent: string,
	isDevDependency: boolean
)
	for _, alias in sortedDependencyAliases(dependencies) do
		local dependency = dependencies[alias]
		if dependency.sourceKind == "registry" then
			validateDependencyVersionConstraint(dependency.version)
			appendRegistryDependency(lines, indent, alias, dependency)
		else
			if dependency.version == nil then
				if isDevDependency then
					continue
				end
				error(`Cannot publish dependency '{alias}': {dependency.sourceKind} dependencies require a version`)
			end
			validateDependencyVersionConstraint(dependency.version)
			local sourcePackageName = getSourcePackageName(alias, dependency)
			appendRegistryDependency(lines, indent, alias, {
				name = sourcePackageName,
				sourceKind = "registry",
				source = sourcePackageName,
				version = dependency.version,
			})
		end
	end
end

local function flattenPackage(package: manifest.PackageManifest, registry: string?): string
	assert(
		package.name ~= nil and package.version ~= nil,
		"Cannot publish a virtual package: package name and version are required"
	)
	local name = package.name :: string
	local version = package.version :: string
	validatePackageVersion(version)

	local lines = {
		"return {",
		"\tpackage = {",
		`\t\tname = {quote(name)},`,
		`\t\tversion = {quote(version)},`,
	}
	table.insert(lines, "\t\tdependencies = {")
	appendDependencies(lines, package.dependencies, "\t\t\t", false)
	table.insert(lines, "\t\t},")
	table.insert(lines, "\t\tdev_dependencies = {")
	appendDependencies(lines, package.devDependencies, "\t\t\t", true)
	table.insert(lines, "\t\t},")
	appendExports(lines, package.exports)
	if package.metadata ~= nil then
		local metadata = serializeMetadataValue(package.metadata, "\t\t", {})
		table.insert(lines, `\t\tmetadata = {metadata},`)
	end
	table.insert(lines, "\t},")
	if registry ~= nil then
		table.insert(lines, `\tregistry = {quote(registry)},`)
	end
	table.insert(lines, "}")

	local generatedManifest = table.concat(lines, "\n") .. "\n"
	manifest.parseString(generatedManifest)
	return generatedManifest
end

return {
	flattenPackage = flattenPackage,
}

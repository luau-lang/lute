local luau = require("@std/luau")
local path = require("@std/path")

local args = { ... }

local function fails(message: string, ok: boolean, result: any)
	assert(not ok, `expected failure, got {result}`)
	assert(string.find(tostring(result), message, 1, true), `expected '{message}' in '{result}'`)
end

local scenarios: { [string]: () -> () } = {}

function scenarios.toplevel()
	local database = require("@Database")
	assert(string.match(database.name, "^%(%d+%) MySQL%-1/src/init%.luau$"), database.name)
end

function scenarios.sharedInstance()
	assert(require("@ServiceA").mysql == require("@Database"))
end

function scenarios.separateInstance()
	local sql = require("@ServiceB").sql
	assert(sql ~= require("@Database"))
	assert(string.match(sql.name, "^%(%d+%) MySQL%-2/src/init%.luau$"), sql.name)
end

function scenarios.mountAliases()
	assert(select(2, require("@Database").probe("@OpenSSL/hash")) == "openssl3")
	assert(select(2, require("@ServiceB").sql.probe("@OpenSSL/hash")) == "openssl1")
end

function scenarios.parentWithinMount()
	assert(select(2, require("@Database").probe("@self/foo")) == "certs")
end

function scenarios.parentStopsAtMountRoot()
	fails("could not get parent", require("@Database").probe("../outside"))
end

function scenarios.topLevelAliasesInvisibleInMounts()
	fails("is not a valid alias", require("@Database").probe("@ServiceA"))
end

function scenarios.diskPathIsNotMount()
	local disk = require("./store/MySQL-8.0.0/src")
	assert(disk ~= require("@Database"))
	assert(string.find(disk.name, "store/MySQL-8.0.0/src/init.luau", 1, true), disk.name)
	fails("is not a valid alias", disk.probe("@OpenSSL/hash"))
end

function scenarios.mountsAliasUndefined()
	fails("is not a valid alias", pcall(require, "@mounts/ServiceA"))
end

function scenarios.caseInsensitiveAliases()
	assert(require("@database") == require("@Database"))
	assert(string.match(require("@DATABASE").name, "MySQL%-1"))
end

function scenarios.aliasChains()
	assert(require("@Db") == require("@Database"))
	assert(select(2, require("@Database").probe("@Crypto/hash")) == "openssl3")
end

function scenarios.configWinsInsideMount()
	assert(select(2, require("@Database").probe("@Override/certs")) == "certs")
end

function scenarios.configSearchStopsAtMountRoot()
	fails("is not a valid alias", require("@Database").probe("@leak"))
end

function scenarios.aliasReentersAbsoluteHierarchy()
	assert(select(2, require("@Database").probe("@Shared")) == "shared")
end

function scenarios.builtinAlias()
	assert(select(2, require("@Database").probe("@Fs")) == require("@std/fs"))
end

function scenarios.singleFileMount()
	local json = require("@Json")
	assert(string.match(json.name, "^%(%d+%) Json$"), json.name)
	fails("could not get parent", json.probe("./sibling"))

	local withoutExtension = require("@JsonWithoutExtension")
	assert(withoutExtension ~= json)
	assert(string.match(withoutExtension.name, "^%(%d+%) JsonWithoutExtension$"), withoutExtension.name)
end

function scenarios.mountRootInit()
	local root = require("@Root")
	assert(string.match(root.name, "^%(%d+%) Root/init%.luau$"), root.name)
	assert(select(2, root.probe("@self/child")) == "child")
end

function scenarios.missingSource()
	fails("@Missing", pcall(require, "@Missing"))
end

function scenarios.configAboveMountsFileIsHidden()
	fails("is not a valid alias", pcall(require, "@outer"))
end

function scenarios.childVm()
	assert(require("@Database").spawnWorker().hash() == "openssl3")
end

function scenarios.resolveModule()
	local resolved = path.format(luau.resolveModule("@OpenSSL/hash", require("@Database").name))
	assert(string.find(resolved, "store/OpenSSL-3.1.0/lib/hash.luau", 1, true), resolved)
end

local scenario = scenarios[args[2]]
assert(scenario, `unknown scenario {args[2]}`)
scenario()

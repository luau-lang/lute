local vm = require("@lute/vm")

local function probe(path: string): (boolean, any)
	return pcall(require, path)
end

local function spawnWorker(): { [any]: any }
	return vm.create("@self/worker")
end

return {
	name = debug.info(1, "s"),
	probe = probe,
	spawnWorker = spawnWorker,
}

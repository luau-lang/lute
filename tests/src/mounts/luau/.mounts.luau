-- A .mounts.luau file returns the same table that a .mounts.json file holds.
-- Comments and helpers like this one are why it exists.
local function mount(source: string, allowedTargets: { string }?)
	return { source = source, allowedTargets = allowedTargets }
end

return {
	mounts = {
		Lib = mount("./store/lib", { "public" }),
		Closed = mount("./store/lib", {}),
		Other = {
			source = "./store/other",
			aliases = { Lib = "@mounts/Lib" },
		},
	},
	aliases = {
		Lib = "@mounts/Lib",
		Closed = "@mounts/Closed",
		Other = "@mounts/Other",
	},
}

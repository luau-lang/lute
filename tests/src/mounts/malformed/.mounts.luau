return {
	mounts = {
		Good = { source = "./good" },
		["Bad/Key"] = { source = "./good" },
		NoSource = {},
		Duplicate = { source = "./good" },
		duplicate = { source = "./good" },
	},
	aliases = {
		Good = "@mounts/Good",
		NoSource = "@mounts/NoSource",
		Duplicate = "@mounts/Duplicate",
		SelfReference = "@self/good",
		Unknown = "@mounts/Unknown",
		Twice = "./good",
		twice = "./good",
	},
}

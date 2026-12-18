-- "aliases" must be a table, which the type checker reports at this line.
-- The type checker can't yet see the typo in "sorce", so Lute's own checks
-- report it instead.
return {
	mounts = {
		Lib = { sorce = "./store/lib" },
	},
	aliases = "@mounts/Lib",
}

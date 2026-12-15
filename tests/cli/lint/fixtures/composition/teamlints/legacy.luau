return {
	name = "team/legacy",
	overrides = {
		{ paths = { "**/legacy.luau" }, ruleconfigs = { noFoo = { severity = "info" } } },
	},
}

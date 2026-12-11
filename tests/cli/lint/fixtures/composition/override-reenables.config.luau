return {
	extends = { require("./teamlints/recommended") },
	overrides = {
		{
			paths = { "**/a/*.luau" },
			ruleconfigs = { noBar = { off = false } },
			overrides = {
				{ paths = { "**/legacy.luau" }, ruleconfigs = { noBar = { off = true } } },
			},
		},
	},
}

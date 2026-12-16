return {
	lute = {
		lint = {
			ignores = {},
			overrides = {
				{
					paths = { "override_enables_no_any.snap.luau" },
					ruleconfigs = {
						no_any = { off = false },
					},
				},
			},
		},
	},
}

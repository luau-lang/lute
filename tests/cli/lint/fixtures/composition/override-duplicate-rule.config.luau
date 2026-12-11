return {
	extends = { require("./teamlints/recommended") },
	overrides = {
		{
			paths = { "**/sample.luau" },
			rules = {
				{
					name = "noFoo",
					lint = function()
						return {}
					end,
				},
			},
		},
	},
}

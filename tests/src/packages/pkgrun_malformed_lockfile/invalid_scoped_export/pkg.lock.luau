return {
	version = 5,
	dependencies = {
		dep = "dep@1.0.0",
	},
	packages = {
		["dep@1.0.0"] = {
			name = "dep",
			installPath = "Packages/dep@1.0.0",
			dependencies = {},
			exports = {
				Public = "target/",
			},
		},
	},
}

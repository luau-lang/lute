return {
	version = 5,
	dependencies = {
		withinit = "withinit",
		noinit = "noinit",
		srconly = "srconly",
		escapes = "escapes",
	},
	devDependencies = {},
	packages = {
		withinit = {
			name = "withinit",
			sourceKind = "path",
			source = "packages/withinit",
			installPath = "packages/withinit",
			dependencies = {},
			exports = {
				util = "util",
				["sub/inner"] = "sub/inner",
			},
		},
		noinit = {
			name = "noinit",
			sourceKind = "path",
			source = "packages/noinit",
			installPath = "packages/noinit",
			dependencies = {},
			exports = {
				base64 = "base64",
				["nested/deep"] = "nested/deep",
				dir = "dir",
			},
		},
		srconly = {
			name = "srconly",
			sourceKind = "path",
			source = "packages/srconly",
			installPath = "packages/srconly",
			dependencies = {},
			exports = {
				src = "src",
			},
		},
		escapes = {
			name = "escapes",
			sourceKind = "path",
			source = "packages/escapes",
			installPath = "packages/escapes",
			dependencies = {},
		},
	},
}

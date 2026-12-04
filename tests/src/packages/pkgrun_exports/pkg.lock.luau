return {
	version = 5,
	dependencies = {
		batteries = "batteries",
		empty = "empty",
		legacy = "legacy",
	},
	packages = {
		batteries = {
			name = "batteries",
			sourceKind = "path",
			source = "packages/batteries",
			installPath = "packages/batteries",
			dependencies = {},
			exports = {
				Base64 = "base64",
				DiffText = "difftext",
				Missing = "missing",
				["nested/Deep"] = "nested/deep",
			},
		},
		empty = {
			name = "empty",
			sourceKind = "path",
			source = "packages/empty",
			installPath = "packages/empty",
			dependencies = {},
			exports = {},
		},
		legacy = {
			name = "legacy",
			sourceKind = "path",
			source = "packages/legacy",
			installPath = "packages/legacy",
			dependencies = {},
		},
	},
}

return {
	default = {
		args = {
			"lint",
			"-c",
			"tests/cli/lint/off_by_default/snapshots/lint.config.luau",
		},
		expectedExitCode = 1,
	},
	overrides = {
		["override_enables_no_any"] = {
			args = {
				"lint",
				"-c",
				"tests/cli/lint/off_by_default/snapshots/override.config.luau",
			},
			expectedExitCode = 1,
		},
		["other_settings_leave_rule_off"] = {
			args = {
				"lint",
				"-c",
				"tests/cli/lint/off_by_default/snapshots/severity_only.config.luau",
			},
			expectedExitCode = 0,
		},
		["unknown_rule_ignored"] = {
			args = {
				"lint",
				"-c",
				"tests/cli/lint/off_by_default/snapshots/unknown_rule.config.luau",
			},
			expectedExitCode = 0,
		},
	},
}

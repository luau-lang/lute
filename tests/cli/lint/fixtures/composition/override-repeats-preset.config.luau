const recommended = require("./teamlints/recommended")

return {
	extends = { recommended },
	overrides = {
		{ paths = { "**/sample.luau" }, extends = { recommended } },
		{ paths = { "**/*.luau" }, extends = { recommended }, ruleconfigs = { noFoo = { severity = "info" } } },
	},
}

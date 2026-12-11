return {
	name = "team/recommended",
	extends = { require("./base") },
	rules = { require("./rules/noFoo"), require("./rules/noBar") },
	ruleconfigs = { noBar = { off = true, options = { label = "preset" } } },
}

local syntax = require("@std/syntax")
local test = require("@std/test")
local visitor = require("@std/syntax/visitor")

-- Every node `visitor.create(visit, options)` passes to `visit`, in order, as `kind` or `kind:tag`.
local function visitedNodes(source: string, options: visitor.CreateOptions?): { string }
	local nodes = {}
	local function visit(node: syntax.CstNode): boolean
		local tag = (node :: any).tag
		table.insert(nodes, if tag then `{node.kind}:{tag}` else node.kind)
		return true
	end
	visitor.visitBlock(syntax.parse(source).root, visitor.create(visit, options))
	return nodes
end

test.suite("visitor.create", function(suite)
	suite:case("calls visit on the way into a node and again from its End callback", function(assert)
		assert.eq(visitedNodes("local x = 1"), {
			"stat:block",
			"stat:local",
			"stat:local",
			"token",
			"local",
			"token",
			"token",
			"expr:number",
			"expr:number",
			"token",
			"expr:number",
			"stat:local",
			"stat:block",
		})
	end)

	suite:case("with visitOnEnd = false, calls visit only on the way into a node", function(assert)
		assert.eq(visitedNodes("local x = 1", { visitOnEnd = false }), {
			"stat:block",
			"stat:local",
			"stat:local",
			"token",
			"local",
			"token",
			"token",
			"expr:number",
			"expr:number",
			"token",
		})
	end)
end)

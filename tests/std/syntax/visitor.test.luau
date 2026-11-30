local syntax = require("@std/syntax")
local test = require("@std/test")
local visitor = require("@std/syntax/visitor")

-- The tags of the statements and expressions `visitor.create(visit, options)` passes to `visit`, in order.
local function visitedTags(source: string, options: visitor.CreateOptions?): { string }
	local tags = {}
	local function visit(node: syntax.CstNode): boolean
		if node.kind == "stat" or node.kind == "expr" then
			table.insert(tags, node.tag)
		end
		return true
	end
	visitor.visitBlock(syntax.parse(source).root, visitor.create(visit, options))
	return tags
end

test.suite("visitor.create", function(suite)
	suite:case("calls visit on the way into a node and again from its End callback", function(assert)
		assert.eq(
			visitedTags("local x = 1"),
			{ "block", "local", "local", "number", "number", "number", "local", "block" }
		)
	end)

	suite:case("with visitOnEnd = false, calls visit only on the way into a node", function(assert)
		assert.eq(visitedTags("local x = 1", { visitOnEnd = false }), { "block", "local", "local", "number", "number" })
	end)
end)

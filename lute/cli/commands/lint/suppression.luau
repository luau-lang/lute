local syntax = require("@std/syntax")
local triviaUtils = require("@std/syntax/utils/trivia")
local types = require("@lint")
local visitor = require("@std/syntax/visitor")

local function statementsOverlapping(block: syntax.CstStatBlock, span: syntax.Span): (number, number)
	local statements = block.statements
	local low, high = 1, #statements + 1
	while low < high do
		local middle = (low + high) // 2
		if syntax.span.endsBefore(statements[middle].location, span) then
			low = middle + 1
		else
			high = middle
		end
	end

	local last = low - 1
	while last < #statements and not syntax.span.endsBefore(span, statements[last + 1].location) do
		last += 1
	end
	return low, last
end

local function parseDirectives(node: syntax.CstNode): { [string]: boolean }
	local directives: { [string]: boolean } = {}

	local leadingTrivia = triviaUtils.leftmostTrivia(node)
	for _, trivia in leadingTrivia do
		if trivia.tag == "blockcomment" or trivia.tag == "comment" then
			for rule in trivia.text:gmatch("lute%-lint%-ignore%((.+)%)") do
				directives[rule] = true -- True means ignore
			end
			for rule in trivia.text:gmatch("lute%-lint%-report%((.+)%)") do
				directives[rule] = false -- False means report
			end
		end
	end

	return directives
end

local function maybeParseDirectives(
	node: syntax.CstNode,
	cache: { [syntax.CstNode]: { [string]: boolean } }
): { [string]: boolean }
	local directives = cache[node]
	if directives == nil then
		directives = parseDirectives(node)

		if node.kind == "stat" and node.tag == "block" then
			-- The logic here is a little different, since we only want suppression to apply to the first statement
			-- Store a sentinel value at this node to avoid reparsing suppressions
			cache[node] = {}
			-- Parse the rules that this node suppresses and attach them to the first statement of the block
			if local firstStatement = node.statements[1] then
				cache[firstStatement] = directives
			end
		end

		cache[node] = directives
	end
	return directives
end

local function violationIsSuppressed(
	violation: types.LintViolation,
	cst: syntax.CstStatBlock,
	directiveCache: { [syntax.CstNode]: { [string]: boolean } },
	globalIgnores: { [string]: true }
): boolean
	local violationSuppressed = globalIgnores[violation.lintname] == true

	-- We want to find the lint directive with the tightest scope that applies to this violation
	local function nodeIsSuppressed(node: syntax.CstNode): boolean
		if syntax.span.subsumes(violation.location, node.location) then
			-- The first node which is fully contained within a violation has the tightest relevant directive
			local directives = maybeParseDirectives(node, directiveCache)
			violationSuppressed = if directives[violation.lintname] ~= nil
				then directives[violation.lintname]
				else violationSuppressed
			-- No other fully contained nodes can affect whether we suppress, so we can stop recursing
			return false
		end

		if not syntax.span.subsumes(node.location, violation.location) then
			-- Violation doesn't come from this node, so don't recurse deeper
			return false
		end

		local directives = maybeParseDirectives(node, directiveCache)

		-- CstStatBlock suppressions should only apply to the first statement, not the block itself
		if node.kind == "stat" and node.tag == "block" then
			return true
		end

		-- Use any directives found on this node to update suppression status
		violationSuppressed = if directives[violation.lintname] ~= nil
			then directives[violation.lintname]
			else violationSuppressed

		-- A deeper node might affect whether we suppress, so continue recursing
		return true
	end

	local suppressionVisitor = visitor.create(nodeIsSuppressed, { visitOnEnd = false })
	suppressionVisitor.visitStatBlock = function(block: syntax.CstStatBlock): boolean
		if nodeIsSuppressed(block) then
			-- Statements that don't overlap the violation can't change whether it's suppressed, so skipping them is safe.
			local first, last = statementsOverlapping(block, violation.location)
			for index = first, last do
				visitor.visitStatement(block.statements[index], suppressionVisitor)
			end
			suppressionVisitor.visitStatBlockEnd(block)
		end
		return false
	end

	visitor.visitBlock(cst, suppressionVisitor)

	return violationSuppressed
end

local function parseGlobalIgnores(trivia: { syntax.Trivia }): { [string]: true }
	local globalIgnores: { [string]: true } = {}

	for _, triv in trivia do
		if triv.tag == "blockcomment" or triv.tag == "comment" then
			for rule in triv.text:gmatch("lute%-lint%-global%-ignore%((.+)%)") do
				globalIgnores[rule] = true
			end
		end
	end

	return globalIgnores
end

local suppression = {}

export type Checker = (violation: types.LintViolation) -> boolean

function suppression.checker(cst: syntax.CstStatBlock): Checker
	local globalIgnores = parseGlobalIgnores(triviaUtils.leftmostTrivia(cst))
	local directiveCache = {}
	return function(violation: types.LintViolation): boolean
		return violationIsSuppressed(violation, cst, directiveCache, globalIgnores)
	end
end

return table.freeze(suppression)

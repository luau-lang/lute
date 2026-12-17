local lintTypes = require("@lint")
local path = require("@std/path")
local query = require("@std/syntax/query")
local stringext = require("@std/stringext")
local syntax = require("@std/syntax")
local printer = require("@std/syntax/printer")
local utils = require("@std/syntax/utils")

local name = "almost_swapped"
local message = "This looks like a failed attempt to swap."
local target = "https://lute.luau.org/cli/lint/almost_swapped.html"

local compFuncs = {}

function compFuncs.exprLocalsSame(a: syntax.CstExprLocal, b: syntax.CstExprLocal): boolean
	return a["local"] == b["local"]
end

function compFuncs.exprGlobalsSame(a: syntax.CstExprGlobal, b: syntax.CstExprGlobal): boolean
	return a.name.text == b.name.text
end

function compFuncs.exprIndexNamesSame(a: syntax.CstExprIndexName, b: syntax.CstExprIndexName): boolean
	if a.index.text ~= b.index.text then
		return false
	end

	return compFuncs.refExprsSame(a.expression, b.expression)
end

function compFuncs.exprIndexExprsSame(a: syntax.CstExprIndexExpr, b: syntax.CstExprIndexExpr): boolean
	if a.index.tag == "string" and b.index.tag == "string" then
		if a.index.value.text ~= b.index.value.text then
			return false
		else
			return compFuncs.refExprsSame(a.expression, b.expression)
		end
	else
		return compFuncs.refExprsSame(a.expression, b.expression) and compFuncs.refExprsSame(a.index, b.index)
	end
end

function compFuncs.refExprsSame(a: syntax.CstExpr, b: syntax.CstExpr): boolean
	if a.tag ~= b.tag then
		return false
	end

	if a.tag == "local" then
		return compFuncs.exprLocalsSame(a, b :: syntax.CstExprLocal)
	elseif a.tag == "global" then
		return compFuncs.exprGlobalsSame(a, b :: syntax.CstExprGlobal)
	elseif a.tag == "indexname" then
		return compFuncs.exprIndexNamesSame(a, b :: syntax.CstExprIndexName)
	elseif a.tag == "index" then
		return compFuncs.exprIndexExprsSame(a, b :: syntax.CstExprIndexExpr)
	else
		return false
	end
end

-- Like `util.containsCommentWithin`. This rule loads on its own when copied into a rules folder, so it can't require
-- `../util`.
local function containsCommentWithin(nodes: { syntax.CstNode }): boolean
	local tokens: { syntax.CstToken } = {}
	for _, node in nodes do
		for _, token in
			query.findAllFromRoot(node, function(n: syntax.CstNode): syntax.CstToken?
				return if n.kind == "token" then n else nil
			end).nodes
		do
			table.insert(tokens, token)
		end
	end
	table.sort(tokens, function(a: syntax.CstToken, b: syntax.CstToken): boolean
		return a.location.beginLine < b.location.beginLine
			or (a.location.beginLine == b.location.beginLine and a.location.beginColumn < b.location.beginColumn)
	end)
	local function hasComment(trivia: { syntax.Trivia }): boolean
		for _, triv in trivia do
			if triv.tag ~= "whitespace" then
				return true
			end
		end
		return false
	end
	for i, token in tokens do
		if (i > 1 and hasComment(token.leadingTrivia)) or (i < #tokens and hasComment(token.trailingTrivia)) then
			return true
		end
	end
	return false
end

-- Report instances of attempted swaps like:
-- a = b; b = a
local function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	_context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	local violations = {}

	local nodes = query.findAllFromRoot(cst, utils.isStatBlock).nodes

	for _, block in nodes do
		for i = 1, #block.statements - 1 do
			local currStat = block.statements[i]
			if currStat.tag ~= "assign" or #currStat.values ~= 1 or #currStat.variables ~= 1 then
				continue
			end

			local nextStat = block.statements[i + 1]
			if nextStat.tag ~= "assign" or #nextStat.values ~= 1 or #nextStat.variables ~= 1 then
				continue
			end

			local currVar, currVal = currStat.variables[1], currStat.values[1]
			local nextVar, nextVal = nextStat.variables[1], nextStat.values[1]

			if compFuncs.refExprsSame(currVar, nextVal) and compFuncs.refExprsSame(nextVar, currVal) then
				-- A comment before the first statement stays where it is, so it isn't printed into the swap.
				local currVarStr = stringext.trim(printer.printNode(currVar, nil, { ignoreComments = true }))
				local currValStr = stringext.trim(printer.printNode(currVal, nil, { ignoreComments = true }))
				local suggestedFix = `{currVarStr}, {currValStr} = {currValStr}, {currVarStr}`

				table.insert(violations, {
					lintname = name,
					location = syntax.span.create({
						beginLine = currStat.location.beginLine,
						beginColumn = currStat.location.beginColumn,
						endLine = nextStat.location.endLine,
						endColumn = nextStat.location.endColumn,
					}),
					message = message,
					severity = "warning" :: "warning", -- LUAUFIX: cast needed because severity isn't inferred as a singleton
					sourcepath = sourcepath,
					-- The fix replaces both statements, so a comment anywhere between them would be lost.
					suggestedfix = if containsCommentWithin({ currStat, nextStat })
						then nil
						else { fix = suggestedFix },
					target = target,
				})
			end
		end
	end

	return violations
end

local rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

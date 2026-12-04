local block = require("../block")
local lintTypes = require("@lint")
local path = require("@std/path")
local query = require("@std/syntax/query")
local syntax = require("@std/syntax")
local utils = require("@std/syntax/utils")

local name = "empty_loop"
local message = "This loop block is empty. Consider removing it or adding to it."
local target = "https://lute.luau.org/cli/lint/empty_loop.html"

-- A call can return a different value on each check, so an empty body can be a wait.
local function conditionHasCall(condition: syntax.CstExpr): boolean
	return #query.findAllFromRoot(condition, utils.isExprCall).nodes > 0
end

local function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	-- Get the comments_count option from the rule configuration
	local commentsCount = false
	if context.options and context.options.comments_count then
		commentsCount = context.options.comments_count :: boolean
	end

	local violations: { lintTypes.LintViolation } = {}

	local function reportIfEmpty(
		body: syntax.CstStatBlock,
		leadingTrivia: { syntax.Trivia },
		trailingTrivia: { syntax.Trivia },
		location: syntax.Span
	)
		if not block.isBlockEmpty(body, commentsCount, leadingTrivia, trailingTrivia) then
			return
		end

		local violation: lintTypes.LintViolation = {
			lintname = name,
			location = location,
			message = message,
			severity = "warning",
			sourcepath = sourcepath,
			target = target,
		}
		table.insert(violations, violation)
	end

	query.findAllFromRoot(cst, utils.isStatWhile):forEach(function(whileStat)
		if conditionHasCall(whileStat.condition) then
			return
		end

		reportIfEmpty(
			whileStat.body,
			whileStat.doKeyword.trailingTrivia,
			whileStat.endKeyword.leadingTrivia,
			whileStat.location
		)
	end)

	query.findAllFromRoot(cst, utils.isStatRepeat):forEach(function(repeatStat)
		if conditionHasCall(repeatStat.condition) then
			return
		end

		reportIfEmpty(
			repeatStat.body,
			repeatStat.repeatKeyword.trailingTrivia,
			repeatStat.untilKeyword.leadingTrivia,
			repeatStat.location
		)
	end)

	query.findAllFromRoot(cst, utils.isStatFor):forEach(function(forStat)
		reportIfEmpty(
			forStat.body,
			forStat.doKeyword.trailingTrivia,
			forStat.endKeyword.leadingTrivia,
			forStat.location
		)
	end)

	query.findAllFromRoot(cst, utils.isStatForIn):forEach(function(forInStat)
		reportIfEmpty(
			forInStat.body,
			forInStat.doKeyword.trailingTrivia,
			forInStat.endKeyword.leadingTrivia,
			forInStat.location
		)
	end)

	return violations
end

local rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

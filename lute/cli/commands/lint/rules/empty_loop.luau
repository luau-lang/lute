const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const util = require("../util")
const utils = require("@std/syntax/utils")

const name = "empty_loop"
const message = "This loop block is empty. Consider removing it or adding to it."
const target = "https://lute.luau.org/cli/lint/empty_loop.html"

-- A call can return a different value on each check, so an empty body can be a wait.
const function conditionHasCall(condition: syntax.CstExpr): boolean
	return #query.findAllFromRoot(condition, utils.isExprCall).nodes > 0
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	-- Get the comments_count option from the rule configuration
	const commentsCount = if context.options and context.options.comments_count
		then context.options.comments_count :: boolean
		else false

	const violations: { lintTypes.LintViolation } = {}

	const function reportIfEmpty(
		body: syntax.CstStatBlock,
		leadingTrivia: { syntax.Trivia },
		trailingTrivia: { syntax.Trivia },
		location: syntax.Span
	)
		if not util.isBlockEmpty(body, commentsCount, leadingTrivia, trailingTrivia) then
			return
		end

		const violation: lintTypes.LintViolation = {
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

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

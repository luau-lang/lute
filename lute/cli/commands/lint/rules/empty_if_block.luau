const lintTypes = require("@lint")
const path = require("@std/path")
const query = require("@std/syntax/query")
const syntax = require("@std/syntax")
const util = require("@std/commands/lint/util")
const utils = require("@std/syntax/utils")

const name = "empty_if_block"
const message = "This `if` block is empty. Consider removing it or adding to it."
const target = "https://lute.luau.org/cli/lint/empty_if_block.html"

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	-- Get the comments_count option from the rule configuration
	const commentsCount = if context.options and context.options.comments_count
		then context.options.comments_count :: boolean
		else false

	-- Find all if statements
	return query.findAllFromRoot(cst, utils.isStatIf):map(function(ifStat): lintTypes.LintViolation?
		-- Check if the then block is empty
		if
			util.isBlockEmpty(
				ifStat.thenBlock,
				commentsCount,
				ifStat.thenKeyword.trailingTrivia,
				if #ifStat.elseifs > 0 -- trailingToken
					then ifStat.elseifs[1].elseIfKeyword.leadingTrivia
					elseif ifStat.elseKeyword then ifStat.elseKeyword.leadingTrivia
					else ifStat.endKeyword.leadingTrivia
			)
		then
			return {
				lintname = name,
				location = ifStat.location,
				message = message,
				severity = "warning",
				sourcepath = sourcepath,
				target = target,
			}
		end

		-- Check elseif blocks
		for i, elseIfStat in ifStat.elseifs do
			if
				util.isBlockEmpty(
					elseIfStat.thenBlock,
					commentsCount,
					elseIfStat.thenKeyword.trailingTrivia,
					if i < #ifStat.elseifs -- trailingToken
						then ifStat.elseifs[i + 1].elseIfKeyword.leadingTrivia
						elseif ifStat.elseKeyword then ifStat.elseKeyword.leadingTrivia
						else ifStat.endKeyword.leadingTrivia
				)
			then
				return {
					lintname = name,
					location = ifStat.location,
					message = message,
					severity = "warning",
					sourcepath = sourcepath,
					target = target,
				}
			end
		end

		-- Check else block if it exists
		if ifStat.elseBlock then
			assert(ifStat.elseKeyword, "elseblock should have an elsekeyword")
			if
				util.isBlockEmpty(
					ifStat.elseBlock,
					commentsCount,
					ifStat.elseKeyword.trailingTrivia,
					ifStat.endKeyword.leadingTrivia
				)
			then
				return {
					lintname = name,
					location = ifStat.location,
					message = message,
					severity = "warning",
					sourcepath = sourcepath,
					target = target,
				}
			end
		end

		return nil
	end).nodes
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

const syntax = require("@std/syntax")

const function containsComment(trivia: { syntax.Trivia }): boolean
	for _, triv in trivia do
		if triv.tag ~= "whitespace" then
			return true
		end
	end
	return false
end

const function isBlockEmpty(
	body: syntax.CstStatBlock,
	commentsCount: boolean,
	leadingTrivia: { syntax.Trivia },
	trailingTrivia: { syntax.Trivia }
): boolean
	-- If the block has statements, it's not empty
	if #body.statements > 0 then
		return false
	end

	-- If comments_count is false, we consider blocks with only comments as empty
	if not commentsCount then
		return true
	end

	-- if comments_count is true, the block is not empty when it contains comments.
	if containsComment(leadingTrivia) or containsComment(trailingTrivia) then
		return false
	end

	return true
end

return table.freeze({
	containsComment = containsComment,
	isBlockEmpty = isBlockEmpty,
})

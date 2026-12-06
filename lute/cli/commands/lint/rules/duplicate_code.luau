const lintTypes = require("@lint")
const path = require("@std/path")
const syntax = require("@std/syntax")
const util = require("../util")
const visitorLib = require("@std/syntax/visitor")

const name = "duplicate_code"
const target = "https://lute.luau.org/cli/lint/duplicate_code.html"
const DEFAULT_MIN_TOKENS = 50

-- A number stands for one local or one literal value, so copies can differ in those.
type Token = string | number

type Window = {
	block: syntax.CstStatBlock,
	first: number,
	last: number,
	fingerprint: string,
	earlier: Window?,
}

const function minTokensOption(options: lintTypes.RuleOptions): number
	const value = options.min_tokens
	if value == nil then
		return DEFAULT_MIN_TOKENS
	end
	if type(value) ~= "number" or value < 1 or math.floor(value) ~= value then
		error("Expected the min_tokens option to be a positive integer")
	end
	return value
end

const function before(left: syntax.Span, right: syntax.Span): boolean
	return left.beginLine < right.beginLine
		or (left.beginLine == right.beginLine and left.beginColumn < right.beginColumn)
end

const function contains(outer: syntax.Span, inner: syntax.Span): boolean
	return not before(inner, outer)
		and (outer.endLine > inner.endLine or (outer.endLine == inner.endLine and outer.endColumn >= inner.endColumn))
end

const function lint(
	cst: syntax.CstStatBlock,
	sourcepath: path.Path?,
	context: lintTypes.RuleContext
): { lintTypes.LintViolation }
	const minTokens = minTokensOption(context.options)

	const ids: { [unknown]: number } = {}
	local idCount = 0
	const function idOf(key: unknown): number
		if ids[key] == nil then
			idCount += 1
			ids[key] = idCount
		end
		return ids[key]
	end

	const renamed: { [syntax.CstToken]: number } = {}
	local current: { Token } = {}
	const tokenVisitor = visitorLib.create()
	function tokenVisitor.visitLocal(node: syntax.CstLocal)
		renamed[node.name] = idOf(node)
		return true
	end
	function tokenVisitor.visitExprLocal(node: syntax.CstExprLocal)
		renamed[node.token] = idOf(node["local"])
		return true
	end
	function tokenVisitor.visitExprConstantNumber(node: syntax.CstExprConstantNumber)
		renamed[node.token] = idOf(`number {node.token.text}`)
		return true
	end
	function tokenVisitor.visitExprConstantString(node: syntax.CstExprConstantString)
		renamed[node.value] = idOf(`string {node.value.text}`)
		return true
	end
	function tokenVisitor.visitToken(token: syntax.CstToken)
		table.insert(current, renamed[token] or token.text)
		return false
	end

	const function tokensOf(stat: syntax.CstStat): { Token }
		current = {}
		visitorLib.visitStatement(stat, tokenVisitor)
		return current
	end

	const function fingerprint(statTokens: { { Token } }, first: number, last: number): string
		const parts: { string } = {}
		const order: { [number]: number } = {}
		local placeholders = 0
		for i = first, last do
			for _, token in statTokens[i] do
				if type(token) == "number" then
					if order[token] == nil then
						placeholders += 1
						order[token] = placeholders
					end
					table.insert(parts, `\1{order[token]}`)
				else
					table.insert(parts, token)
				end
			end
		end
		return table.concat(parts, "\0")
	end

	const blocks: { syntax.CstStatBlock } = {}
	const blockVisitor = visitorLib.create()
	function blockVisitor.visitStatBlock(block: syntax.CstStatBlock)
		table.insert(blocks, block)
		return true
	end
	visitorLib.visitBlock(cst, blockVisitor)

	const windowsByBlock: { { Window } } = {}
	const allWindows: { Window } = {}
	for _, block in blocks do
		const statTokens = {}
		for i, stat in block.statements do
			statTokens[i] = tokensOf(stat)
		end

		const windows: { Window } = {}
		for first = 1, #block.statements do
			local count = 0
			for last = first, #block.statements do
				count += #statTokens[last]
				if count >= minTokens then
					const window: Window = {
						block = block,
						first = first,
						last = last,
						fingerprint = fingerprint(statTokens, first, last),
					}
					table.insert(windows, window)
					table.insert(allWindows, window)
					break
				end
			end
		end
		table.insert(windowsByBlock, windows)
	end

	table.sort(allWindows, function(left: Window, right: Window)
		return before(left.block.statements[left.first].location, right.block.statements[right.first].location)
	end)

	const firstSeen: { [string]: Window } = {}
	for _, window in allWindows do
		const earlier = firstSeen[window.fingerprint]
		if earlier == nil then
			firstSeen[window.fingerprint] = window
		elseif earlier.block ~= window.block or earlier.last < window.first then
			window.earlier = earlier
		end
	end

	type Region = { span: syntax.Span, earlierLine: number }
	const regions: { Region } = {}
	for _, windows in windowsByBlock do
		local open: Region? = nil
		local openLast = 0
		for _, window in windows do
			const earlier = window.earlier
			if earlier == nil then
				continue
			end
			const statements = window.block.statements
			if open and window.first <= openLast + 1 then
				openLast = math.max(openLast, window.last)
				open.span = util.spanFrom(open.span, statements[openLast].location)
			else
				open = {
					span = util.spanFrom(statements[window.first].location, statements[window.last].location),
					earlierLine = earlier.block.statements[earlier.first].location.beginLine,
				}
				openLast = window.last
				table.insert(regions, open :: Region)
			end
		end
	end

	const violations: { lintTypes.LintViolation } = {}
	for _, region in regions do
		local nested = false
		for _, other in regions do
			if other ~= region and contains(other.span, region.span) then
				nested = true
				break
			end
		end
		if not nested then
			const violation: lintTypes.LintViolation = {
				lintname = name,
				location = region.span,
				message = `This code repeats the code starting on line {region.earlierLine}, apart from any local names and literal values. Consider moving it into a function.`,
				severity = "info",
				sourcepath = sourcepath,
				target = target,
			}
			table.insert(violations, violation)
		end
	end

	return violations
end

const rule: lintTypes.LintRule = {
	name = name,
	lint = lint,
}

return table.freeze(rule)

const doc = require("./doc")

export type Options = {
	read width: number?,
	read indentWidth: number?,
	read enableTabs: boolean?,
}

-- "flat" mode means the group is allowed to print on one line
-- "break" mode means the group must print on multiple lines
type Mode = "flat" | "break"

-- A unit of pending work: a doc plus the indent level and layout mode it
-- inherited from its enclosing group.
type Step = { read level: number, read mode: Mode, read doc: doc.Doc }

const function makeStep(level: number, mode: Mode, node: doc.Doc): Step
	return table.freeze({ level = level, mode = mode, doc = node })
end

-- Queues `parts` onto a stack of pending work so that they pop in order.
const function pushParts(stack: { Step }, level: number, mode: Mode, parts: { read [number]: doc.Doc })
	for index = #parts, 1, -1 do
		table.insert(stack, makeStep(level, mode, parts[index]))
	end
end

-- The branch a choice takes when its enclosing group is laid out in `mode`.
const function branchFor(node: doc.ChoiceDoc, mode: Mode): doc.Doc
	return if mode == "break" then node.broken else node.flat
end

-- Columns `text` takes up, counting each UTF-8 code point as one. Text that is
-- not valid UTF-8 falls back to one column per byte.
const function columns(text: string): number
	return utf8.len(text) or #text
end

-- Widths already computed during this render, keyed by node. Docs are immutable
-- and the width of a subtree does not depend on where it lands, so an entry can
-- never go stale.
type FlatWidths = { [doc.Doc]: number }

-- Columns `node` takes up printed flat, or `math.huge` when printing it reaches
-- the end of a line, so it cannot be charged as one width and has to be walked.
-- Text is opaque, so a newline inside it ends the line wherever it is printed.
const function flatWidth(node: doc.Doc, widths: FlatWidths): number
	if typeof(node) == "string" then
		-- Keyed by value rather than identity, so not worth caching.
		return if string.find(node, "\n", 1, true) then math.huge else columns(node)
	end

	const cached = widths[node]
	if cached ~= nil then
		return cached
	end

	local width
	if node.tag == "newline" then
		width = math.huge
	elseif node.tag == "concat" then
		width = 0
		for _, part in node.parts do
			width += flatWidth(part, widths)
		end
	elseif node.tag == "indent" then
		-- Indentation is only spent after a newline, never on the line in hand.
		width = flatWidth(node.contents, widths)
	elseif node.tag == "group" then
		width = if node.shouldBreak then math.huge else flatWidth(node.contents, widths)
	elseif node.tag == "choice" then
		width = flatWidth(node.flat, widths)
	else
		-- A suffix prints once the line has ended, so it costs the line nothing.
		width = 0
	end

	widths[node] = width
	return width
end

-- Whether each doc already computed during this render contains a hard break,
-- keyed by node. Cached for the same reason as `FlatWidths`.
type HardBreaks = { [doc.Doc]: boolean }

-- Whether printing `node` flat would still produce a hard newline: a `newline`,
-- or a group forced to break. Newlines inside text do not count, since text
-- prints the same either way and has no layout of its own to decide. A group
-- for which this holds has to break, which is what carries a hard newline out
-- to every enclosing group.
const function hasHardBreak(node: doc.Doc, breaks: HardBreaks): boolean
	if typeof(node) == "string" then
		return false
	end

	const cached = breaks[node]
	if cached ~= nil then
		return cached
	end

	local result = false
	if node.tag == "newline" then
		result = true
	elseif node.tag == "concat" then
		for _, part in node.parts do
			if hasHardBreak(part, breaks) then
				result = true
				break
			end
		end
	elseif node.tag == "indent" then
		result = hasHardBreak(node.contents, breaks)
	elseif node.tag == "group" then
		result = node.shouldBreak or hasHardBreak(node.contents, breaks)
	elseif node.tag == "choice" then
		result = hasHardBreak(node.flat, breaks)
	end
	-- A suffix prints once the line has ended, so it never breaks the line.

	breaks[node] = result
	return result
end

-- Whether `first`, followed by the work already queued in `rest`, reaches the
-- end of the current line within `remaining` columns. `rest` is only read.
-- Indent levels ride along but never cost anything, since measuring stops at
-- the newline that any indentation would apply to.
const function fits(first: Step, rest: { Step }, remaining: number, widths: FlatWidths, breaks: HardBreaks): boolean
	const work: { Step } = { first }
	local restIndex = #rest

	while remaining >= 0 do
		local current: Step
		if #work > 0 then
			current = table.remove(work) :: Step
		elseif restIndex >= 1 then
			current = rest[restIndex]
			restIndex -= 1
		else
			-- Ran out of work without overflowing, so the line ends here.
			return true
		end

		const node = current.doc
		if typeof(node) == "string" then
			const lineEnd = string.find(node, "\n", 1, true)
			if lineEnd ~= nil then
				-- The line ends inside the text, so only its first line is charged.
				return remaining >= columns(string.sub(node, 1, lineEnd - 1))
			end
			remaining -= columns(node)
			continue
		end

		if current.mode == "flat" then
			-- A flat subtree is charged whole rather than walked. Only one that
			-- ends the line partway through has to be taken apart.
			const width = flatWidth(node, widths)
			if width < math.huge then
				remaining -= width
				continue
			end
		end

		if node.tag == "concat" then
			pushParts(work, current.level, current.mode, node.parts)
		elseif node.tag == "indent" then
			table.insert(work, makeStep(current.level + 1, current.mode, node.contents))
		elseif node.tag == "group" then
			const mode: Mode = if hasHardBreak(node, breaks) then "break" else current.mode
			table.insert(work, makeStep(current.level, mode, node.contents))
		elseif node.tag == "choice" then
			table.insert(work, makeStep(current.level, current.mode, branchFor(node, current.mode)))
		elseif node.tag == "newline" then
			return true
		end
		-- `suffix` costs nothing until the line actually ends.
	end

	return false
end

-- The text rendered so far, along with the column the next character lands on.
-- The column is tracked as text is appended rather than derived at the end,
-- because deciding whether a group fits needs it partway through.
type Writer = { chunks: { string }, column: number }

-- Appends `text`, which may span lines, and leaves the cursor on its last line.
const function writeText(writer: Writer, text: string)
	table.insert(writer.chunks, text)
	const lastLine = string.match(text, "[^\n]*$") :: string
	if #lastLine == #text then
		writer.column += columns(text)
	else
		writer.column = columns(lastLine)
	end
end

-- Drops trailing spaces and tabs from the output, so that breaking twice in a
-- row leaves a genuinely blank line rather than an indented one.
const function trimTrailingSpace(chunks: { string })
	while #chunks > 0 do
		const trimmed = (string.gsub(chunks[#chunks], "[ \t]+$", ""))
		if trimmed ~= "" then
			chunks[#chunks] = trimmed
			return
		end
		-- The chunk was blank all the way through, so keep walking back.
		table.remove(chunks)
	end
end

-- Ends the current line and opens the next one indented to `level`.
const function writeBreak(writer: Writer, enableTabs: boolean, indentWidth: number, level: number)
	trimTrailingSpace(writer.chunks)
	const prefix = if enableTabs then string.rep("\t", level) else string.rep(" ", level * indentWidth)
	table.insert(writer.chunks, `\n{prefix}`)
	-- A tab is charged as `indentWidth` columns, so that the width budget does
	-- not depend on how indentation happens to be spelled.
	writer.column = level * indentWidth
end

-- Moves the suffixes deferred so far onto `stack`, so they print next in the
-- order they were registered.
const function scheduleSuffixes(stack: { Step }, suffixes: { Step })
	for index = #suffixes, 1, -1 do
		table.insert(stack, suffixes[index])
	end
	table.clear(suffixes)
end

const layoutLib = {}

function layoutLib.render(root: doc.Doc, options: Options?): string
	const width = if options and options.width then options.width else 120
	const indentWidth = if options and options.indentWidth then options.indentWidth else 4
	const enableTabs = if options and options.enableTabs ~= nil then options.enableTabs else true

	const writer: Writer = { chunks = {}, column = 0 }

	const widths: FlatWidths = {}
	const breaks: HardBreaks = {}
	-- Suffixes wait here until the line they were registered on ends.
	const suffixes: { Step } = {}
	const stack: { Step } = { makeStep(0, "break", root) }

	while #stack > 0 do
		const current = table.remove(stack) :: Step
		const node = current.doc

		if typeof(node) == "string" then
			writeText(writer, node)
		elseif node.tag == "concat" then
			pushParts(stack, current.level, current.mode, node.parts)
		elseif node.tag == "indent" then
			table.insert(stack, makeStep(current.level + 1, current.mode, node.contents))
		elseif node.tag == "group" then
			local mode: Mode
			if hasHardBreak(node, breaks) then
				mode = "break"
			elseif current.mode == "flat" then
				-- The enclosing group was measured whole, this one included.
				mode = "flat"
			else
				const flat = makeStep(current.level, "flat", node.contents)
				mode = if fits(flat, stack, width - writer.column, widths, breaks) then "flat" else "break"
			end
			table.insert(stack, makeStep(current.level, mode, node.contents))
		elseif node.tag == "choice" then
			table.insert(stack, makeStep(current.level, current.mode, branchFor(node, current.mode)))
		elseif node.tag == "suffix" then
			table.insert(suffixes, makeStep(current.level, current.mode, node.contents))
		elseif node.tag == "newline" then
			if #suffixes > 0 then
				-- Print what was deferred, then arrive at this newline again.
				table.insert(stack, current)
				scheduleSuffixes(stack, suffixes)
			else
				writeBreak(writer, enableTabs, indentWidth, current.level)
			end
		end

		-- A suffix registered on the last line has no newline left to trigger it.
		if #stack == 0 and #suffixes > 0 then
			scheduleSuffixes(stack, suffixes)
		end
	end

	return table.concat(writer.chunks)
end

return table.freeze(layoutLib)

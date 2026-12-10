--!strict
--!native
-- @std/syntax/printer

local triviaUtils = require("./utils/trivia")
local types = require("./types")
local visitor = require("./visitor")

local printerLib = {}

type PrintVisitor = visitor.Visitor & {
	result: buffer,
	cursor: number,
	replacements: types.Replacements,
	write: (self: PrintVisitor, str: string) -> (),
	maybeSeparate: (self: PrintVisitor) -> (),
	printTrivia: (self: PrintVisitor, trivia: types.Trivia) -> (),
	printTriviaList: (self: PrintVisitor, trivia: { types.Trivia }) -> (),
	printToken: (self: PrintVisitor, token: types.CstToken) -> (),
	printString: (self: PrintVisitor, expr: types.CstExprConstantString | types.CstTypeSingletonString) -> (),
	printInterpolatedString: (self: PrintVisitor, expr: types.CstExprInterpString) -> (),
	printReplacement: (self: PrintVisitor, node: types.CstNode, replacement: types.Replacement) -> (),
	printTableTypeItem: (self: PrintVisitor, node: types.CstTableTypeItem) -> (),
	ignoreWhitespace: boolean,
	ignoreComments: boolean,
}
local function exhaustiveMatch(value: never): never
	error(`Unknown value in exhaustive match: {value}`)
end

local function printTrivia(self: PrintVisitor, trivia: types.Trivia)
	if trivia.tag == "whitespace" then
		if not self.ignoreWhitespace then
			self:write(trivia.text)
		end
	elseif trivia.tag == "comment" or trivia.tag == "blockcomment" then
		if self.ignoreComments then
			return
		end
		if self.ignoreWhitespace then
			self:maybeSeparate()
			-- A single-line comment would swallow the next token without a newline after it.
			self:write(if trivia.tag == "comment" then trivia.text .. "\n" else trivia.text)
		else
			self:write(trivia.text)
		end
	else
		exhaustiveMatch(trivia.tag)
	end
end

local function printTriviaList(self: PrintVisitor, trivia: { types.Trivia })
	for _, trivia in trivia do
		self:printTrivia(trivia)
	end
end

local function printToken(self: PrintVisitor, token: types.CstToken)
	if self.replacements[token] ~= nil then
		self:printReplacement(token, self.replacements[token])
		return
	end

	self:printTriviaList(token.leadingTrivia)
	if token.text ~= "" then
		self:maybeSeparate()
	end
	self:write(token.text)
	self:printTriviaList(token.trailingTrivia)
end

local function printString(self: PrintVisitor, expr: types.CstExprConstantString | types.CstTypeSingletonString)
	if self.replacements[expr] ~= nil then
		self:printReplacement(expr, self.replacements[expr])
		return
	end

	self:printTriviaList(expr.value.leadingTrivia)
	self:maybeSeparate()

	if expr.quoteStyle == "single" then
		self:write(`'{expr.value.text}'`)
	elseif expr.quoteStyle == "double" then
		self:write(`"{expr.value.text}"`)
	elseif expr.quoteStyle == "block" then
		local equals = string.rep("=", expr.blockDepth)
		self:write(`[{equals}[{expr.value.text}]{equals}]`)
	elseif expr.quoteStyle == "interp" then
		self:write("`" .. expr.value.text .. "`")
	else
		exhaustiveMatch(expr.quoteStyle)
	end

	self:printTriviaList(expr.value.trailingTrivia)
end

local function printInterpolatedString(self: PrintVisitor, expr: types.CstExprInterpString)
	if self.replacements[expr] ~= nil then
		self:printReplacement(expr, self.replacements[expr])
		return
	end

	for i = 1, #expr.strings do
		self:printTriviaList(expr.strings[i].leadingTrivia)
		local opening = if i == 1 then "`" else "}"
		local closing = if i == #expr.strings then "`" else "{"
		self:maybeSeparate()
		self:write(opening .. expr.strings[i].text .. closing)
		self:printTriviaList(expr.strings[i].trailingTrivia)

		if i < #expr.strings then
			visitor.visitExpression(expr.expressions[i], self)
		end
	end
end

local function printTableTypeItem(self: PrintVisitor, node: types.CstTableTypeItem)
	if node.access then
		printToken(self, node.access)
	end
	if node.kind == "indexer" then
		printToken(self, node.indexerOpen)
		visitor.visitType(node.key, self)
		printToken(self, node.indexerClose)
	elseif node.kind == "property" then
		if node.indexerOpen then
			printToken(self, node.indexerOpen)
		end

		if node.quoteStyle then
			local quote = if node.quoteStyle == "single" then "'" else '"'
			self:maybeSeparate()
			self:write(quote)
			self:printTriviaList(node.key.leadingTrivia)
			self:write(node.key.text)
			self:printTriviaList(node.key.trailingTrivia)
			self:write(quote)
		else
			printToken(self, node.key)
		end

		if node.indexerClose then
			printToken(self, node.indexerClose)
		end
	else
		exhaustiveMatch(node.kind)
	end
	printToken(self, node.colon)
	visitor.visitType(node.value, self)
	if node.separator then
		printToken(self, node.separator)
	end
end

local function printReplacement(self: PrintVisitor, node: types.CstNode, replacement: types.Replacement)
	assert(typeof(replacement) == "string" or typeof(replacement) == "table", "Unsupported replacement type")

	local replacementContent = if typeof(replacement) == "string" then replacement else replacement.content
	local preserveTrivia = if typeof(replacement) == "table" then replacement.preserveTrivia ~= false else true

	if preserveTrivia then
		if local leftmostTrivia = triviaUtils.leftmostTrivia(node) then
			self:printTriviaList(leftmostTrivia)
		end
	end

	self:write(replacementContent)

	if preserveTrivia then
		if local rightmostTrivia = triviaUtils.rightmostTrivia(node) then
			self:printTriviaList(rightmostTrivia)
		end
	end
end

local function maybeSeparate(self: PrintVisitor)
	-- With source whitespace omitted, a token needs a space before it or it joins the previous token.
	if self.ignoreWhitespace and self.cursor > 0 then
		local previous = buffer.readu8(self.result, self.cursor - 1)
		if previous ~= 32 and previous ~= 10 then
			self:write(" ")
		end
	end
end

local function write(self: PrintVisitor, str: string)
	local totalSize = self.cursor + #str
	local bufferSize = buffer.len(self.result)

	if totalSize >= bufferSize then
		repeat
			bufferSize *= 2
		until bufferSize >= totalSize

		local newBuffer = buffer.create(bufferSize)
		buffer.copy(newBuffer, 0, self.result)
		self.result = newBuffer
	end

	buffer.writestring(self.result, self.cursor, str)
	self.cursor = totalSize
end

local function printVisitor(replacements: types.Replacements?, options: types.PrintOptions?)
	local result = buffer.create(1024)
	local cursor = 0

	local printer: PrintVisitor = {} :: PrintVisitor

	-- The visitor library doesn't use methods, so we access replacements through a closure
	local function maybeReplace(node: types.CstNode): boolean
		if replacements == nil then
			return true
		end
		local replacement: types.Replacement? = replacements[node]
		if replacement == nil then
			return true
		end
		printer:printReplacement(node, replacement)
		return false
	end

	printer = visitor.create(maybeReplace) :: PrintVisitor

	printer.result = result
	printer.cursor = cursor
	printer.replacements = if replacements ~= nil then replacements else {} :: types.Replacements
	printer.write = write
	printer.maybeSeparate = maybeSeparate
	printer.printTrivia = printTrivia
	printer.printTriviaList = printTriviaList
	printer.printToken = printToken
	printer.printString = printString
	printer.printInterpolatedString = printInterpolatedString
	printer.printReplacement = printReplacement
	printer.printTableTypeItem = printTableTypeItem
	printer.visitExprInterpString = function(node: types.CstExprInterpString)
		printer:printInterpolatedString(node)
		return false
	end
	printer.visitTypeSingletonString = function(node: types.CstTypeSingletonString)
		printer:printString(node)
		return false
	end
	printer.visitToken = function(node: types.CstToken)
		printer:printToken(node)
		return false
	end
	printer.visitExprConstantString = function(node: types.CstExprConstantString)
		printer:printString(node)
		return false
	end
	printer.visitTableTypeItem = function(node: types.CstTableTypeItem)
		printer:printTableTypeItem(node)
		return false
	end
	printer.ignoreWhitespace = options ~= nil and options.ignoreWhitespace == true
	printer.ignoreComments = options ~= nil and options.ignoreComments == true

	return printer
end

--- Returns `node` as source text, optionally applying `replacements` to substitute specific nodes with new text.
function printerLib.printNode(
	node: types.CstNode,
	replacements: types.Replacements?,
	options: types.PrintOptions?
): string
	local printer = printVisitor(replacements, options)
	visitor.visit(node, printer)
	return buffer.readstring(printer.result, 0, printer.cursor)
end

--- Returns an entire parsed file as source text, including the EOF token, optionally applying `replacements`.
function printerLib.printFile(
	result: types.CstParseResult,
	replacements: types.Replacements?,
	options: types.PrintOptions?
): string
	local printer = printVisitor(replacements, options)
	visitor.visitBlock(result.root, printer)
	visitor.visitToken(result.eof, printer)
	return buffer.readstring(printer.result, 0, printer.cursor)
end

return table.freeze(printerLib)

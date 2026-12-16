const test = require("@std/test")

const lower = require("@commands/format/lower")
const printer = require("@std/syntax/printer")
const layout = require("@commands/format/layout")
const syntax = require("@std/syntax")

test.suite("FormatLower", function(suite)
	suite:case("file reprints the parsed source including eof trivia", function(assert)
		const source = "const x = 1\n-- eof\n"
		const rendered = layout.render(lower.file(source))
		assert.eq(rendered, printer.printFile(syntax.parse(source)))
		assert.strContains(rendered, "-- eof")
	end)

	suite:case("block reprints the whole statement list", function(assert)
		const source = "const x = 1\n\nreturn x\n"
		const parsed = syntax.parse(source)
		assert.eq(layout.render(lower.block(parsed.root)), printer.printNode(parsed.root))
	end)
end)

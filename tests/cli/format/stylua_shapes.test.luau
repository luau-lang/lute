const test = require("@std/test")

const doc = require("@commands/format/doc")
const layout = require("@commands/format/layout")

type Doc = doc.Doc

-- Indentation prints as one tab per level, so `indentWidth` only feeds the column
-- arithmetic that decides what fits.
const OPTS: layout.Options = { width = 40, indentWidth = 4 }

const function tableDoc(fields: { string }): Doc
	const items: { Doc } = {}
	for _, field in fields do
		table.insert(items, field)
	end
	return doc.group(doc.concat({
		"{",
		doc.indent(doc.concat({
			doc.softspace,
			doc.concat(items, doc.concat({ ",", doc.softspace })),
			doc.choice({ broken = "," }),
		})),
		doc.softspace,
		"}",
	}))
end

test.suite("StyluaShapes", function(suite)
	-- StyLua hugs a lone table argument: the call parens stay flat while the
	-- table breaks. Expressed by simply omitting the softlines inside the parens.
	suite:case("hugs a lone table argument", function(assert)
		const hugged = doc.group(doc.concat({
			"print(",
			tableDoc({ 'foo_variable = "some long value"', "bar = 2" }),
			")",
		}))
		assert.eq(layout.render(hugged, OPTS), 'print({\n\tfoo_variable = "some long value",\n\tbar = 2,\n})')
	end)

	suite:case("the same shape collapses when it fits", function(assert)
		const hugged = doc.group(doc.concat({
			"print(",
			tableDoc({ "a = 1" }),
			")",
		}))
		assert.eq(layout.render(hugged, OPTS), "print({ a = 1 })")
	end)

	-- The non-hug shape, for comparison: softlines inside the parens make the
	-- parens break too. Both shapes are reachable, so the lowering picks.
	suite:case("expands the parens when the lowering asks for it", function(assert)
		const expanded = doc.group(
			doc.concat({
				"print(",
				doc.indent(doc.concat({ doc.softline, tableDoc({ "bar" }) })),
				doc.softline,
				")",
			}),
			{ shouldBreak = true }
		)
		assert.eq(layout.render(expanded, OPTS), "print(\n\t{ bar }\n)")
	end)

	-- StyLua prefers hanging the RHS after `=` over breaking the call it
	-- contains. Offering the break in the *outer* group gets this for free: the
	-- outer group breaks first, then the RHS is re-measured on its fresh line
	-- and fits flat. No line-count comparison needed.
	suite:case("hangs after = rather than breaking the RHS call", function(assert)
		const callDoc = doc.group(doc.concat({
			"someFunction(",
			doc.indent(doc.concat({
				doc.softline,
				doc.concat({ "aaaa", "bbbb", "cccc", "ddd" }, doc.concat({ ",", doc.softspace })),
			})),
			doc.softline,
			")",
		}))
		const assignment = doc.group(doc.concat({
			"const x =",
			doc.indent(doc.concat({ doc.softspace, callDoc })),
		}))
		assert.eq(layout.render(assignment, OPTS), "const x =\n\tsomeFunction(aaaa, bbbb, cccc, ddd)")
	end)

	-- StyLua hangs a call chain one indent level, not aligned to the receiver.
	suite:case("hangs a call chain at one indent level", function(assert)
		const chain = doc.group(doc.concat({
			"Promise.new()",
			doc.indent(doc.concat({
				doc.softline,
				":andThen(callThis)",
				doc.softline,
				":andThen(other)",
			})),
		}))
		assert.eq(layout.render(chain, OPTS), "Promise.new()\n\t:andThen(callThis)\n\t:andThen(other)")
	end)

	-- StyLua adds one level per precedence boundary in a hung binop chain.
	suite:case("nests indent per precedence level in a binop chain", function(assert)
		const inner = doc.group(doc.concat({
			"aaaaaaaaaaaaaaaaaaaa",
			doc.indent(doc.concat({ doc.softspace, ".. bbbbbbbbbbbbbbbbbbbb" })),
		}))
		const outer = doc.group(doc.concat({
			inner,
			doc.indent(doc.concat({ doc.softspace, "and cccccccccccccccccccc" })),
		}))
		assert.eq(
			layout.render(outer, OPTS),
			"aaaaaaaaaaaaaaaaaaaa\n\t.. bbbbbbbbbbbbbbbbbbbb\n\tand cccccccccccccccccccc"
		)
	end)

	-- A multiline string is one opaque text node: its interior lines must not
	-- pick up the surrounding indentation.
	suite:case("keeps a multiline string interior unindented inside a block", function(assert)
		const body = doc.concat({
			"const x = [[\nconst emotes = {\n\t[1] = 2,\n}\n]]",
			doc.newline,
			"return x",
		})
		const block = doc.concat({
			"do",
			doc.indent(doc.concat({ doc.newline, body })),
			doc.newline,
			"end",
		})
		assert.eq(
			layout.render(block, OPTS),
			"do\n\tconst x = [[\nconst emotes = {\n\t[1] = 2,\n}\n]]\n\treturn x\nend"
		)
	end)

	-- StyLua indents comments on a closing token one level deeper than the token.
	suite:case("can indent a comment deeper than its closing token", function(assert)
		const d = doc.concat({
			"foo(",
			doc.indent(doc.concat({ doc.newline, "bar", doc.newline, "-- why" })),
			doc.newline,
			")",
		})
		assert.eq(layout.render(d, OPTS), "foo(\n\tbar\n\t-- why\n)")
	end)
end)

const test = require("@std/test")

const doc = require("@commands/format/doc")
const layout = require("@commands/format/layout")

type Doc = doc.Doc

--- `foo(a, b)`, which is the shape most of the breaking behavior hangs off of.
const function call(name: string, args: { string }): Doc
	const items: { Doc } = {}
	for _, arg in args do
		table.insert(items, arg)
	end
	return doc.group(doc.concat({
		name .. "(",
		doc.indent(doc.concat({
			doc.softline,
			doc.concat(items, doc.concat({ ",", doc.softspace })),
		})),
		doc.softline,
		")",
	}))
end

test.suite("FormatRender", function(suite)
	suite:case("renders text verbatim", function(assert)
		assert.eq(layout.render("const x = 1"), "const x = 1")
	end)

	suite:case("renders none as nothing", function(assert)
		assert.eq(layout.render(doc.none), "")
		assert.eq(layout.render(doc.concat({ "a", doc.none, "b" })), "ab")
	end)

	suite:case("concat omits the separator around a single part", function(assert)
		assert.eq(layout.render(doc.concat({ "a" }, ", ")), "a")
		assert.eq(layout.render(doc.concat({ "a", "b" }, ", ")), "a, b")
		assert.eq(layout.render(doc.concat({}, ", ")), "")
	end)

	suite:case("concat without a separator puts nothing between parts", function(assert)
		assert.eq(layout.render(doc.concat({ "a", "b" })), "ab")
	end)

	suite:case("keeps a group flat when it fits", function(assert)
		assert.eq(layout.render(call("foo", { "a", "b" }), { width = 80 }), "foo(a, b)")
	end)

	suite:case("breaks a group that exceeds the width", function(assert)
		const rendered = layout.render(call("foo", { "a", "b" }), { width = 4 })
		assert.eq(rendered, "foo(\n\ta,\n\tb\n)")
	end)

	suite:case("breaks at exactly one column over the width", function(assert)
		-- `foo(ab)` is 7 columns.
		assert.eq(layout.render(call("foo", { "ab" }), { width = 7 }), "foo(ab)")
		assert.eq(layout.render(call("foo", { "ab" }), { width = 6 }), "foo(\n\tab\n)")
	end)

	suite:case("renders softspace as a space when flat and a newline when broken", function(assert)
		const d = doc.group(doc.concat({ "a", doc.softspace, "b" }))
		assert.eq(layout.render(d, { width = 80 }), "a b")
		assert.eq(layout.render(d, { width = 1 }), "a\nb")
	end)

	suite:case("renders softline as nothing when flat", function(assert)
		const d = doc.group(doc.concat({ "a", doc.softline, "b" }))
		assert.eq(layout.render(d, { width = 80 }), "ab")
		assert.eq(layout.render(d, { width = 1 }), "a\nb")
	end)

	suite:case("newline forces every enclosing group to break", function(assert)
		const inner = doc.group(doc.concat({ "b", doc.newline, "c" }))
		const outer = doc.group(doc.concat({ "a", doc.softspace, inner }))
		-- The width is ample, so only the newline can be forcing these breaks.
		assert.eq(layout.render(outer, { width = 80 }), "a\nb\nc")
	end)

	suite:case("shouldBreak breaks a group that would otherwise fit", function(assert)
		const d = doc.group(doc.concat({ "a", doc.softspace, "b" }), { shouldBreak = true })
		assert.eq(layout.render(d, { width = 80 }), "a\nb")
	end)

	suite:case("a nested shouldBreak group forces the enclosing group to break", function(assert)
		const inner = doc.group(doc.concat({ "b", doc.softspace, "c" }), { shouldBreak = true })
		const outer = doc.group(doc.concat({ "a", doc.softspace, inner }))
		assert.eq(layout.render(outer, { width = 80 }), "a\nb\nc")
	end)

	suite:case("charges each indent level as indentWidth columns when measuring", function(assert)
		-- `f(ab)` is 5 columns, after one tab charged as 4.
		const d = doc.indent(doc.concat({ doc.newline, call("f", { "ab" }) }))
		assert.eq(layout.render(d, { width = 9, indentWidth = 4 }), "\n\tf(ab)")
		assert.eq(layout.render(d, { width = 8, indentWidth = 4 }), "\n\tf(\n\t\tab\n\t)")
	end)

	suite:case("indents with one tab per level", function(assert)
		const d = doc.indent(doc.indent(doc.concat({ doc.newline, "a" })))
		assert.eq(layout.render(d), "\n\t\ta")
	end)

	suite:case("indents with spaces scaled by indentWidth when tabs are off", function(assert)
		const d = doc.indent(doc.concat({ doc.newline, "a" }))
		assert.eq(layout.render(d, { enableTabs = false, indentWidth = 2 }), "\n  a")
		assert.eq(layout.render(d, { enableTabs = false, indentWidth = 4 }), "\n    a")
	end)

	suite:case("leaves blank lines free of trailing indentation", function(assert)
		const d = doc.indent(doc.concat({
			doc.newline,
			"a",
			doc.newline,
			doc.newline,
			"b",
		}))
		assert.eq(layout.render(d), "\n\ta\n\n\tb")
	end)

	suite:case("choice selects a branch by the enclosing group's layout", function(assert)
		const d = doc.group(doc.concat({
			"{",
			doc.indent(doc.concat({
				doc.softline,
				doc.concat({ "a", "b" }, doc.concat({ ",", doc.softspace })),
				doc.choice({ broken = "," }),
			})),
			doc.softline,
			"}",
		}))
		assert.eq(layout.render(d, { width = 80 }), "{a, b}")
		assert.eq(layout.render(d, { width = 4 }), "{\n\ta,\n\tb,\n}")
	end)

	suite:case("choice does not count its broken branch when measuring", function(assert)
		-- `ab` fits in 2 columns only if the trailing comma is left out.
		const d = doc.group(doc.concat({ "ab", doc.choice({ broken = "," }) }))
		assert.eq(layout.render(d, { width = 2 }), "ab")
	end)

	suite:case("suffix defers content to the end of the line", function(assert)
		const d = doc.concat({
			"const x = 1",
			doc.suffix(" -- trail"),
			doc.newline,
			"const y = 2",
		})
		assert.eq(layout.render(d), "const x = 1 -- trail\nconst y = 2")
	end)

	suite:case("suffix does not swallow code that follows its token", function(assert)
		const d = doc.concat({
			"foo(",
			doc.suffix(" -- why"),
			"a)",
			doc.newline,
			"bar()",
		})
		assert.eq(layout.render(d), "foo(a) -- why\nbar()")
	end)

	suite:case("suffix inside a flat group moves to the end of the group's line", function(assert)
		const d = doc.concat({
			doc.group(doc.concat({ "f(", doc.suffix(" -- c"), doc.softline, "a", doc.softline, ")" })),
			doc.newline,
			"x",
		})
		-- The comment costs the line nothing, so the group still fits in 4 columns.
		assert.eq(layout.render(d, { width = 4 }), "f(a) -- c\nx")
	end)

	suite:case("suffix pending at the end of the doc is still emitted", function(assert)
		const d = doc.concat({ "x", doc.suffix(" -- c") })
		assert.eq(layout.render(d), "x -- c")
	end)

	suite:case("text spanning newlines resets the column", function(assert)
		const block = "[[\nlong long long\n]]"
		const tail = doc.group(doc.concat({ "a", doc.softspace, "b" }))
		-- Only 2 columns are used after the last newline, so `a b` still fits.
		assert.eq(layout.render(doc.concat({ block, tail }), { width = 5 }), "[[\nlong long long\n]]a b")
	end)

	suite:case("text spanning newlines does not break the enclosing group", function(assert)
		const d = doc.group(doc.concat({
			"f(",
			doc.indent(doc.concat({ doc.softline, "[[\nx\n]]" })),
			doc.softline,
			")",
		}))
		-- `f([[` fits, and the text ends the line on its own, so the group stays
		-- flat instead of moving the string onto a line of its own.
		assert.eq(layout.render(d, { width = 80 }), "f([[\nx\n]])")
	end)

	suite:case("text spanning newlines still breaks a group whose first line overflows", function(assert)
		const d = doc.group(doc.concat({
			"f(",
			doc.indent(doc.concat({ doc.softline, "[[\nx\n]]" })),
			doc.softline,
			")",
		}))
		-- `f([[` is 4 columns, so it does not fit in 3.
		assert.eq(layout.render(d, { width = 3 }), "f(\n\t[[\nx\n]]\n)")
	end)

	suite:case("a hard newline still breaks the enclosing group", function(assert)
		const d = doc.group(doc.concat({ "f(", doc.softline, "a", doc.newline, "b", doc.softline, ")" }))
		assert.eq(layout.render(d, { width = 80 }), "f(\na\nb\n)")
	end)

	suite:case("measures text in code points rather than bytes", function(assert)
		-- `aéé b` is 5 columns but 7 bytes.
		const d = doc.group(doc.concat({ "aéé", doc.softspace, "b" }))
		assert.eq(layout.render(d, { width = 5 }), "aéé b")
	end)

	suite:case("tracks the column in code points after printed text", function(assert)
		-- `éééé` leaves the cursor at column 4, so `a b` fits in the 3 left.
		const d = doc.concat({ "éééé", doc.group(doc.concat({ "a", doc.softspace, "b" })) })
		assert.eq(layout.render(d, { width = 7 }), "ééééa b")
	end)

	suite:case("measures the first line of multiline text in code points", function(assert)
		-- `f(éé` is 4 columns but 6 bytes, and the line ends there.
		const d = doc.group(doc.concat({ "f(", doc.softline, "éé\nx" }))
		assert.eq(layout.render(d, { width = 4 }), "f(éé\nx")
	end)

	suite:case("measures invalid UTF-8 in bytes", function(assert)
		const d = doc.group(doc.concat({ "\xff\xff", doc.softspace, "b" }))
		assert.eq(layout.render(d, { width = 4 }), "\xff\xff b")
		assert.eq(layout.render(d, { width = 3 }), "\xff\xff\nb")
	end)

	suite:case("measuring charges only the first line of the text that follows", function(assert)
		const block = "[[\nlong long long long\n]]"
		const d = doc.concat({ doc.group(doc.concat({ "a", doc.softspace, "b" })), block })
		-- `a b[[` is 5 columns and the line ends there, so the group is not
		-- charged for the rest of the text.
		assert.eq(layout.render(d, { width = 5 }), "a b" .. block)
	end)

	suite:case("a group nested in a flat group stays flat", function(assert)
		const inner = doc.group(doc.concat({ "(", doc.softline, "x", doc.softline, ")" }))
		const outer = doc.group(doc.concat({ "f", inner }))
		assert.eq(layout.render(outer, { width = 80 }), "f(x)")
	end)

	suite:case("breaks only the groups that need it", function(assert)
		const inner = call("inner", { "a", "b" })
		const outer = doc.group(doc.concat({
			"outer(",
			doc.indent(doc.concat({ doc.softline, inner })),
			doc.softline,
			")",
		}))
		-- `outer(inner(a, b))` is 18 columns; `inner(a, b)` alone is 11, so the
		-- outer group breaks and the inner one stays flat.
		assert.eq(layout.render(outer, { width = 17 }), "outer(\n\tinner(a, b)\n)")
	end)

	suite:case("defaults to 120 columns", function(assert)
		-- `foo(...)` adds 5 columns to its argument.
		const fits = string.rep("a", 115)
		const overflows = string.rep("a", 116)
		assert.eq(layout.render(call("foo", { fits })), `foo({fits})`)
		assert.eq(layout.render(call("foo", { overflows })), `foo(\n\t{overflows}\n)`)
	end)
end)

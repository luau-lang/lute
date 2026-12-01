--!strict
local test = require("@std/test")
local document = require("@commands/lsp/document")
local uri = require("@commands/lsp/uri")

test.suite("LspDocuments", function(suite)
	suite:case("utf16PositionsIncludeSurrogatesAndCrlf", function(assert)
		local doc = document.new("file:///test.luau", "/test.luau", "aé😀z\r\nnext\n", 1)
		assert.eq(document.toAnalysis(doc, { line = 0, character = 4 }), { line = 0, column = 7 })
		assert.eq(document.fromAnalysis(doc, { line = 0, column = 7 }), { line = 0, character = 4 })
		assert.eq(document.offset(doc, { line = 0, character = 99 }), 8)
		assert.eq(document.offset(doc, { line = 1, character = 0 }), 10)
		assert.eq(document.offset(doc, { line = 2, character = 0 }), #doc.text)
		assert.eq(pcall(document.offset, doc, { line = 0, character = 3 }), false)
		assert.eq(pcall(document.offset, doc, { line = 99, character = 0 }), false)
	end)

	suite:case("incrementalChangesAreSequentialAndAtomic", function(assert)
		local original = document.new("file:///test.luau", "/test.luau", "a😀z\nsecond", 1)
		local updated = document.change(original, {
			{ range = { start = { line = 0, character = 1 }, ["end"] = { line = 0, character = 3 } }, text = "BC" },
			{ range = { start = { line = 0, character = 2 }, ["end"] = { line = 1, character = 3 } }, text = "!" },
		}, 2)
		assert.eq(updated.text, "aB!ond")
		assert.eq(updated.version, 2)
		assert.eq(original.text, "a😀z\nsecond")
		assert.eq(document.change(updated, { { text = "stale" } }, 1), updated)
		assert.eq(document.change(updated, { { text = "duplicate" } }, 2), updated)
		assert.eq(document.change(updated, { { text = "replacement" } }, 3).text, "replacement")
		local ok = pcall(function()
			return document.change(original, {
				{ text = "changed" },
				{
					range = { start = { line = 0, character = 5 }, ["end"] = { line = 0, character = 1 } },
					text = "bad",
				},
			}, 3)
		end)
		assert.eq(ok, false)
		assert.eq(original.text, "a😀z\nsecond")
	end)

	suite:case("emptyDocumentsAndInvalidUtf8DoNotBreakRanges", function(assert)
		local empty = document.new("file:///test.luau", "/test.luau", "", nil)
		assert.eq(document.offset(empty, { line = 0, character = 42 }), 0)
		assert.eq(document.fromAnalysis(empty, { line = 20, column = 42 }), { line = 0, character = 0 })
		local invalid = document.new("file:///test.luau", "/test.luau", "\255x", nil)
		assert.eq(document.fromAnalysis(invalid, { line = 0, column = 2 }), { line = 0, character = 2 })
	end)

	suite:case("loneCarriageReturnsMapToLuauBytePositions", function(assert)
		local doc = document.new("file:///test.luau", "/test.luau", "first\r😀next\r\nlast\n", 1)
		assert.eq(document.offset(doc, { line = 1, character = 2 }), 10)
		assert.eq(document.toAnalysis(doc, { line = 1, character = 2 }), { line = 0, column = 10 })
		assert.eq(document.fromAnalysis(doc, { line = 0, column = 10 }), { line = 1, character = 2 })
		assert.eq(document.toAnalysis(doc, { line = 2, character = 0 }), { line = 1, column = 0 })
		assert.eq(document.fromAnalysis(doc, { line = 1, column = 2 }), { line = 2, character = 2 })
	end)
end)

test.suite("LspUris", function(suite)
	suite:case("fileUriRoundTrips", function(assert)
		local file = "/workspace/a b/é😀#100%.luau"
		local encoded = uri.fromPath(file)
		assert.strContains(encoded, "a%20b")
		assert.strContains(encoded, "%23100%25.luau")
		assert.eq(uri.toPath(encoded), file)
		assert.eq(uri.toPath("file://localhost/tmp/a%20b.luau"), "/tmp/a b.luau")
		assert.eq(uri.toPath("FILE:///tmp/test.luau"), "/tmp/test.luau")
		assert.eq(uri.toPath("file:///tmp/a+b.luau"), "/tmp/a+b.luau")
	end)

	suite:case("windowsAndUncPaths", function(assert)
		assert.eq(uri.fromPath("c:\\Users\\a b\\main.luau"), "file:///C:/Users/a%20b/main.luau")
		assert.eq(uri.toPath("file:///c:/Users/a%20b/main.luau"), "C:/Users/a b/main.luau")
		assert.eq(uri.fromPath("\\\\server\\share\\main.luau"), "file://server/share/main.luau")
		assert.eq(uri.toPath("file://server/share/main.luau"), "//server/share/main.luau")
	end)

	suite:case("rejectsMalformedUris", function(assert)
		for _, value in
			{
				"untitled:test",
				"https://example.com/test",
				"file:///tmp/%",
				"file:///tmp/%Q0",
				"file:///tmp/%00",
				"file:///tmp/a#fragment",
			}
		do
			assert.eq(pcall(uri.toPath, value), false)
		end
	end)
end)

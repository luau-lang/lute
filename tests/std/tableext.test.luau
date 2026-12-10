local tableext = require("@std/tableext")
local test = require("@std/test")

test.suite("TableExt", function(suite)
	suite:case("mapAndFilter", function(assert)
		local t: { [string]: number } = { a = 1, b = 2, c = 3 }
		local mapped = tableext.map(t, function(v: number)
			return v * 2
		end)
		assert.eq(mapped.a, 2)
		assert.eq(mapped.b, 4)
		assert.eq(mapped.c, 6)

		local filtered = tableext.filter(t, function(v: number)
			return v % 2 == 1
		end)
		assert.eq(filtered.a, 1)
		assert.eq(filtered.b, nil)
		assert.eq(filtered.c, 3)
	end)

	suite:case("find", function(assert)
		local a: { [string]: number } = { a = 1, b = 2, c = 3 }
		local b: { number } = { 1, 2, 3 }
		local c: { number } = { 1, 1, 2 }
		local d = {}
		local foundA, indexA = tableext.find(a, function(v: number)
			return v % 2 == 0
		end)
		assert.eq(foundA, 2)
		assert.eq(indexA, "b")
		local foundB, indexB = tableext.find(b, function(v: number)
			return v == 3
		end)
		assert.eq(foundB, 3)
		assert.eq(indexB, 3)
		local foundC = tableext.find(c, function(v: number)
			return v == 1
		end)
		assert.eq(foundC, 1)
		local foundD = tableext.find(d, function()
			return true
		end)
		assert.eq(foundD, nil)
	end)

	suite:case("extend", function(assert)
		local a: { number } = { 1, 2 }
		local b: { number } = { 3, 4 }
		local c: { number } = { 5, 6 }
		tableext.extend(a, b, c)
		assert.eq(#a, 6)
		assert.eq(a[3], 3)
		assert.eq(a[4], 4)
		assert.eq(a[5], 5)
		assert.eq(a[6], 6)
	end)

	suite:case("combine", function(assert)
		local a = { ["a"] = 1, ["b"] = 2 }
		local b = { ["b"] = 3, ["c"] = 4 }
		local c = { ["c"] = 1, ["d"] = 5 }
		tableext.combine(a, b, c)
		assert.eq(a["a"], 1)
		assert.eq(a["b"], 3)
		assert.eq(a["c"], 1)
		assert.eq(a["d"], 5)
	end)

	suite:case("deepCombine", function(assert)
		local a = { x = 1, nested = { a = 1, deeper = { keep = true } }, list = { 1, 2 } }
		local b = { y = 2, nested = { b = 2, deeper = { added = true } }, list = { 3 } }
		local c = { y = 3, nested = { a = 10 } }
		local result = tableext.deepCombine(a, b, c)

		-- mutates and returns tbl
		assert.eq(result, a)
		-- later tables win, nested tables merge key by key at every level
		assert.eq(a, {
			x = 1,
			y = 3,
			nested = { a = 10, b = 2, deeper = { keep = true, added = true } },
			-- arrays replace instead of merging
			list = { 3 },
		})
	end)

	suite:case("deepCombineReplacesWithEmptyTablesAndNonTables", function(assert)
		local a = { emptied = { a = 1 }, scalar = { a = 1 }, becomesTable = 1, mapToArray = { a = 1 } }
		tableext.deepCombine(a, { emptied = {}, scalar = 5, becomesTable = { b = 2 }, mapToArray = { 1, 2 } })
		assert.eq(a, { emptied = {}, scalar = 5, becomesTable = { b = 2 }, mapToArray = { 1, 2 } })

		-- an array in tbl is replaced by a map too
		local b = { arrayToMap = { 1, 2 } }
		tableext.deepCombine(b, { arrayToMap = { a = 1 } })
		assert.eq(b, { arrayToMap = { a = 1 } })

		-- the top level always merges, like combine
		local c = { a = 1 }
		tableext.deepCombine(c, {})
		assert.eq(c, { a = 1 })
	end)

	suite:case("deepCombineKeyMatrix", function(assert)
		-- What tbl and the later table hold at the same key: nothing, a non-table, a map or an array
		local kinds = { "absent", "value", "map", "array" }
		local samples: { [string]: { [string]: unknown } } = {
			target = { value = 1, map = { a = 1, shared = 1 }, array = { 1, 2 } },
			source = { value = 2, map = { b = 2, shared = 2 }, array = { 3 } },
		}
		local function copy(value: unknown): unknown
			return if typeof(value) == "table" then tableext.deepClone(value) else value
		end
		local function expected(targetKind: string, sourceKind: string): unknown
			if sourceKind == "absent" then
				return samples.target[targetKind]
			elseif targetKind == "map" and sourceKind == "map" then
				return { a = 1, b = 2, shared = 2 }
			end
			return samples.source[sourceKind]
		end

		for _, targetKind in kinds do
			for _, sourceKind in kinds do
				local tbl: { [string]: unknown } = { key = copy(samples.target[targetKind]) }
				tableext.deepCombine(tbl, { key = copy(samples.source[sourceKind]) })
				assert.eq(
					{ targetKind, sourceKind, tbl.key },
					{ targetKind, sourceKind, expected(targetKind, sourceKind) }
				)
			end
		end
	end)

	suite:case("deepCombineDoesNotMutateLaterTables", function(assert)
		local source = { nested = { a = 1 }, list = { 1 } }
		local target = {}
		tableext.deepCombine(target, source)
		tableext.deepCombine(target, { nested = { b = 2 } })

		assert.eq(target, { nested = { a = 1, b = 2 }, list = { 1 } })
		assert.eq(source, { nested = { a = 1 }, list = { 1 } })
		assert.eq(rawequal(target.nested, source.nested), false)
		assert.eq(rawequal(target.list, source.list), false)
	end)

	suite:case("isArray", function(assert)
		assert.eq(tableext.isArray({}), true)
		assert.eq(tableext.isArray({ 1, 2, 3 }), true)
		assert.eq(tableext.isArray({ "a", { 1 }, false }), true)
		assert.eq(tableext.isArray({ [1] = "a", [2] = "b" }), true)

		assert.eq(tableext.isArray({ a = 1 }), false)
		assert.eq(tableext.isArray({ 1, 2, a = 3 }), false)
		-- gaps and keys that aren't positive integers
		assert.eq(tableext.isArray({ [1] = "a", [3] = "c" }), false)
		assert.eq(tableext.isArray({ [2] = "b", [5] = "e" }), false)
		assert.eq(tableext.isArray({ [0] = "a" }), false)
		assert.eq(tableext.isArray({ [1.5] = "a" }), false)
		assert.eq(tableext.isArray({ [-1] = "a" }), false)
	end)

	suite:case("keys", function(assert)
		local a = { a = 1, b = 2, c = 3 }
		local keys = tableext.keys(a)
		for _, key in keys do
			assert.neq(a[key], nil)
		end
	end)

	suite:case("values", function(assert)
		local a = { a = 1, b = 2, c = 3 }
		local values = tableext.values(a)
		for _, value in a do
			assert.neq(table.find(values, value), nil)
		end
		assert.eq(#values, 3)
	end)

	suite:case("reverse", function(assert)
		-- in-place
		local a = { 1, 2, 3 }
		tableext.reverse(a, true)
		assert.eq(a, { 3, 2, 1 })

		-- return new
		local b = { 4, 5, 6 }
		local c = tableext.reverse(b)
		assert.eq(b, { 4, 5, 6 })
		assert.eq(c, { 6, 5, 4 })
	end)

	suite:case("toSet", function(assert)
		local a = { 1, 2, 4, 2, 1 }
		local setA = tableext.toSet(a)
		assert.that(setA[1])
		assert.that(setA[2])
		assert.eq(setA[3], nil)
		assert.that(setA[4])
		assert.eq(setA[5], nil)

		local setSize = #tableext.keys(setA)
		assert.eq(setSize, 3)
		assert.neq(setSize, #a)

		-- Sanity check: sets created using an array of numbers don't break from having "gaps" between the number keys.

		local foundKeys: { number } = {}
		for key, value in setA do
			assert.that(value)
			table.insert(foundKeys, key)
		end
		assert.eq(#foundKeys, setSize)
		assert.that(setA[foundKeys[1]])
		assert.that(setA[foundKeys[2]])
		assert.that(setA[foundKeys[3]])

		local b = { "a", "b", "c", "a" }
		local setB = tableext.toSet(b)
		assert.that(setB["a"])
		assert.that(setB["b"])
		assert.that(setB["c"])
		assert.eq(setB["d"], nil)
		assert.eq(#tableext.keys(setB), 3)
		assert.neq(#tableext.keys(setB), #b)

		local empty = {}
		local emptySet = tableext.toSet(empty)
		assert.eq(#emptySet, 0)
	end)

	suite:case("any", function(assert)
		local a = { 1, 2, 3, 4, 5 }
		local hasEven = tableext.any(a, function(v: number)
			return v % 2 == 0
		end)
		assert.that(hasEven)

		local hasGreaterThanFive = tableext.any(a, function(v: number)
			return v > 5
		end)
		assert.eq(hasGreaterThanFive, false)

		a = {}
		local anyInEmpty = tableext.any(a, function(_: number)
			return true
		end)
		assert.eq(anyInEmpty, false)
	end)

	suite:case("anyReadOnlyArray", function(assert)
		const function hasEven(values: { read number }): boolean
			return tableext.any(values, function(v: number)
				return v % 2 == 0
			end)
		end

		assert.that(hasEven({ 1, 2, 3 }))
		assert.eq(hasEven({ 1, 3 }), false)
	end)

	suite:case("all", function(assert)
		local a = { 2, 4, 6, 8 }
		local allEven = tableext.all(a, function(v: number)
			return v % 2 == 0
		end)
		assert.that(allEven)

		local allLessThanEight = tableext.all(a, function(v: number)
			return v < 8
		end)
		assert.eq(allLessThanEight, false)

		a = {}
		local allInEmpty = tableext.all(a, function(_: number)
			return false
		end)
		assert.that(allInEmpty)
	end)

	suite:case("mapConcat", function(assert)
		local nums = { 1, 2, 3 }
		local result = tableext.mapConcat(nums, function(v: number)
			return tostring(v)
		end)
		assert.eq(result, "123")

		local withSep = tableext.mapConcat(nums, function(v: number)
			return tostring(v)
		end, ", ")
		assert.eq(withSep, "1, 2, 3")

		local words = { "hello", "world" }
		local joined = tableext.mapConcat(words, function(v: string)
			return v
		end, " ")
		assert.eq(joined, "hello world")

		local empty: { number } = {}
		local emptyResult = tableext.mapConcat(empty, function(v: number)
			return tostring(v)
		end, ",")
		assert.eq(emptyResult, "")

		local single = { 42 }
		local singleResult = tableext.mapConcat(single, function(v: number)
			return tostring(v)
		end, ",")
		assert.eq(singleResult, "42")
	end)

	suite:case("deepClone", function(assert)
		-- Empty table
		local empty = {}
		local emptyClone = tableext.deepClone(empty)
		assert.eq(#emptyClone, 0)
		assert.that(emptyClone ~= empty)

		-- Flat table: clone has same values
		local flat = { a = 1, b = 2, c = 3 }
		local flatClone = tableext.deepClone(flat)
		assert.eq(flatClone.a, 1)
		assert.eq(flatClone.b, 2)
		assert.eq(flatClone.c, 3)
		assert.that(flatClone ~= flat)

		-- Flat table: mutating clone does not affect original
		flatClone.a = 99
		assert.eq(flat.a, 1)

		-- Array-like table
		local arr = { 10, 20, 30 }
		local arrClone = tableext.deepClone(arr)
		assert.eq(arrClone[1], 10)
		assert.eq(arrClone[2], 20)
		assert.eq(arrClone[3], 30)
		assert.that(arrClone ~= arr)

		-- Nested table: clone is deep (independent nested tables)
		local nested = { x = { y = { z = 42 } } }
		local nestedClone = tableext.deepClone(nested)
		assert.eq(nestedClone.x.y.z, 42)
		assert.that(nestedClone.x ~= nested.x)
		assert.that(nestedClone.x.y ~= nested.x.y)

		-- Nested table: mutating a nested clone does not affect original
		nestedClone.x.y.z = 0
		assert.eq(nested.x.y.z, 42)

		-- Mixed table: nested arrays and dicts
		local mixed = { nums = { 1, 2, 3 }, meta = { count = 3 } }
		local mixedClone = tableext.deepClone(mixed)
		assert.eq(mixedClone.nums[1], 1)
		assert.eq(mixedClone.meta.count, 3)
		assert.that(mixedClone.nums ~= mixed.nums)
		assert.that(mixedClone.meta ~= mixed.meta)

		mixedClone.nums[1] = 99
		mixedClone.meta.count = 99
		assert.eq(mixed.nums[1], 1)
		assert.eq(mixed.meta.count, 3)

		-- Cyclic table
		local a = { arbitrary = 1 }
		local b = { prev = a }
		a.next = b
		local cyclicClone: typeof(a)
		assert.never.throws(function()
			cyclicClone = tableext.deepClone(a)
		end)
		assert.eq(cyclicClone.arbitrary, 1)
		assert.eq(cyclicClone.next.prev.arbitrary, 1)
		assert.that(cyclicClone.next.prev ~= a)
		assert.that(cyclicClone.next.prev == cyclicClone) -- cyclic edge correctly points to clone of a, not original
		assert.that(cyclicClone ~= a)

		local shared = { x = 1 }
		local t = { a = shared, b = shared }
		local clone = tableext.deepClone(t)
		assert.that(clone.a == clone.b)
		assert.that(clone.a ~= shared)
		assert.that(clone.b ~= shared)

		-- Throws with non-table input
		assert.throws(function()
			tableext.deepClone(1)
		end)

		-- Preserving metatables
		local mt = {
			__index = function(_, k)
				return k .. "!"
			end,
		}
		local withMt = setmetatable({ a = 1 }, mt)
		local mtCloneDefault = tableext.deepClone(withMt)
		assert.eq(getmetatable(mtCloneDefault), nil) -- metatables not preserved by default

		local mtClonePreserved = tableext.deepClone(withMt, { preserveMetatables = true })
		assert.eq(getmetatable(mtClonePreserved), mt)
		assert.eq(mtClonePreserved.a, 1)
		assert.eq(mtClonePreserved.missing, "missing!") -- __index works

		-- Nested metatable preservation
		local innerMt = {
			__index = function()
				return 99
			end,
		}
		local nestedMt = { inner = setmetatable({ x = 1 }, innerMt) }
		local nestedMtClone = tableext.deepClone(nestedMt, { preserveMetatables = true })
		assert.that(nestedMtClone.inner ~= nestedMt.inner)
		assert.eq(getmetatable(nestedMtClone.inner), innerMt)
		assert.eq(nestedMtClone.inner.x, 1)
		assert.eq(nestedMtClone.inner.anything, 99)

		-- Doesn't throw on / ignores protected metatables
		local protectedMt = {
			__metatable = "nice",
		}
		local tbl = setmetatable({ a = 1 }, protectedMt)
		local noMtClone
		assert.never.throws(function()
			noMtClone = tableext.deepClone(tbl, { preserveMetatables = true })
		end)
		assert.eq(getmetatable(noMtClone), nil)

		-- Deep cloning keys
		local keyTable = { id = "key1" }
		local withTableKey = {}
		withTableKey[keyTable] = "value1"

		local keyClone = tableext.deepClone(withTableKey, { cloneKeys = true })
		-- The table key should have been cloned (not the same reference)
		for k, v in keyClone do
			assert.eq(typeof(k), "table")
			assert.that(k ~= keyTable) -- key is a clone, not original
			assert.eq(k.id, "key1")
			assert.eq(v, "value1")
		end

		-- Without cloneKeys, table keys are kept as-is
		local noKeyClone = tableext.deepClone(withTableKey)
		for k, _ in noKeyClone do
			assert.that(k == keyTable) -- same reference
		end

		-- Frozen table preservation
		local frozen = table.freeze({ key = "value" })
		local clonedFrozen = tableext.deepClone(frozen, { preserveFrozen = true })
		assert.eq(frozen, clonedFrozen)
		assert.that(table.isfrozen(clonedFrozen))

		local nestedFrozen = { key = table.freeze({ "cool" }) }
		local nestedFrozenClone = tableext.deepClone(nestedFrozen, { preserveFrozen = true })
		assert.eq(nestedFrozenClone, nestedFrozen)
		assert.that(not table.isfrozen(nestedFrozenClone))
		assert.that(table.isfrozen(nestedFrozenClone.key))

		-- Correctly clones tables with iter metamethod
		local overwrittenIter = setmetatable({ a = 1, b = { 2, 3 } }, {
			__iter = function(self)
				local index = 0
				return function()
					index += 1
					return self.b[index]
				end
			end,
		})

		local copiedIter = tableext.deepClone(overwrittenIter)
		assert.that(copiedIter.a)
		assert.that(copiedIter.b)
		assert.eq(copiedIter.a, overwrittenIter.a)
		assert.eq(copiedIter.b, overwrittenIter.b)
	end)
end)

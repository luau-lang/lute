local function fails(alias: string)
	local ok, err = pcall(require, alias)
	assert(not ok and string.find(tostring(err), "is not a valid alias", 1, true), `{alias}: {err}`)
end

assert(require("@Good") == "good")
fails("@NoSource")
fails("@Duplicate")
fails("@SelfReference")
fails("@Unknown")
fails("@Twice")

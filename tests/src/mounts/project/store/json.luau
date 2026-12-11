local function probe(path: string): (boolean, any)
	return pcall(require, path)
end

return {
	name = debug.info(1, "s"),
	probe = probe,
}

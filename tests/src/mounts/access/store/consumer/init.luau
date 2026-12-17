local function probe(path: string)
	return pcall(require, path)
end

return { name = "consumer", probe = probe }

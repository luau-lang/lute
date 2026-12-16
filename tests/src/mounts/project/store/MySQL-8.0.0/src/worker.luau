local function hash(): string
	return require("@OpenSSL/hash")
end

return {
	hash = hash,
}

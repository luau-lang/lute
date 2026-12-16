local shared = require("./shared")

local function get(): string
	return shared.value
end

return get

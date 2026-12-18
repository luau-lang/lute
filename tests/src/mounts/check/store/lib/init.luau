local dep = require("@Dep")

local function quadruple(value: number): number
	return dep.double(dep.double(value))
end

return {
	quadruple = quadruple,
}

-- `lute check` is written in C++, and calls the function returned here to apply `lute.check.ignores`.

const configs = require("./configs")
const parseIgnores = require("./parseIgnores")
const path = require("@std/path")

const ignores = configs.findConfiguredIgnores("check")

return function(file: string): boolean
	return ignores ~= nil and parseIgnores.isIgnored(ignores, path.format(path.resolve(file)), false)
end

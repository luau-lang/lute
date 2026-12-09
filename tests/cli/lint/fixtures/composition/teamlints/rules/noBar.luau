const query = require("@std/syntax/query")

-- Reports the string "bar", with options.label in the message
return {
	name = "noBar",
	lint = function(cst: any, sourcepath: any, context: any)
		return query
			.findAllFromRoot(cst, function(n: any)
				return if n.tag == "string" and n.value.text == "bar" then n else nil
			end)
			:mapToArray(function(n: any)
				return {
					lintname = "noBar",
					severity = "warning",
					message = `no bar label={context.options.label}`,
					location = n.location,
					sourcepath = sourcepath,
				}
			end)
	end,
}

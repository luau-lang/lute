const query = require("@std/syntax/query")

-- Reports the string "foo", with globals.team.mode in the message
return {
	name = "noFoo",
	lint = function(cst: any, sourcepath: any, context: any)
		return query
			.findAllFromRoot(cst, function(n: any)
				return if n.tag == "string" and n.value.text == "foo" then n else nil
			end)
			:mapToArray(function(n: any)
				return {
					lintname = "noFoo",
					severity = "warning",
					message = `no foo mode={context.globals.team.mode}`,
					location = n.location,
					sourcepath = sourcepath,
				}
			end)
	end,
}

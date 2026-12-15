-- The rules in `rules/`. The default ones run without config. The optional ones are turned on by naming
-- them in `-r` or `rulepaths`, which loads them from the executable and needs no file on disk.
const default = {
	"almost_swapped",
	"constant_table_comparison",
	"divide_by_zero",
	"duplicate_keys",
	"empty_if_block",
	"empty_loop",
	"global_function_in_scope",
	"ifs_same_cond",
	"parenthesized_conditions",
	"suspicious_reverse_loop",
	"unused_variable",
}

const optional = {
	"if_same_then_else",
	"no_any",
	"prefer_const",
	"reassigned_parameter",
}

const optionalNames: { [string]: true } = {}
for _, name in optional do
	optionalNames[name] = true
end

const function isOptional(name: string): boolean
	return optionalNames[name] == true
end

return table.freeze({ default = default, optional = optional, isOptional = isOptional })

const cli = require("@batteries/cli")
const format = require("@self/format")
const fs = require("@std/fs")
const path = require("@std/path")
const process = require("@std/process")

const configs = require("./lib/configs")
const files = require("./lib/files")

const DESCRIPTION = [[

Format Luau source files. Experimental: formatting is still under development, and its output will change.
]]

const function getPositiveInteger(args: cli.Parser, name: string): number?
	const raw = args:get(name)
	if raw == nil then
		return nil
	end
	const value = tonumber(raw)
	if value == nil or value < 1 or value ~= math.floor(value) then
		print(`Error: --{name} must be a positive integer, got '{raw}'.`)
		process.exit(1)
	end
	return value
end

const function main(...: string)
	const args = cli.parser()
	args:add("help", "flag", { help = "Show this help message", aliases = { "h" } })
	args:add("verbose", "flag", { help = "Enable verbose output", aliases = { "v" } })
	args:add("check", "flag", { help = "Check formatting; exit 1 if any file is unformatted", aliases = { "c" } })
	args:add("no-ignore", "flag", { help = "Format every input, even ones matching lute.format.ignores" })
	args:add("width", "option", { help = "Layout column width (default: 120)" })
	args:add("indent-width", "option", { help = "Columns per indent level (default: 4)" })
	args:add("use-spaces", "flag", { help = "Indent with spaces instead of tabs" })
	args:add("files", "variadic", { help = "Files or directories to format (defaults to current directory)" })
	args:parse({ ... })

	if args:has("help") then
		print(args:usage("lute format"))
		print(DESCRIPTION)
		print(args:help())
		return
	end

	const check = args:has("check")
	const verbose = args:has("verbose")
	const options = table.freeze({
		width = getPositiveInteger(args, "width"),
		indentWidth = getPositiveInteger(args, "indent-width"),
		enableTabs = not args:has("use-spaces"),
	})

	local inputPaths = args:variadics()
	if #inputPaths == 0 then
		inputPaths = table.freeze({ "." })
	end

	const failed: { string } = {}
	const needsFormatting: { string } = {}

	local sourceFiles = files.getSourceFiles(inputPaths, verbose)
	if not args:has("no-ignore") then
		const ignores = configs.findConfiguredIgnores("format")
		sourceFiles = files.filterIgnored(sourceFiles, ignores, verbose)
	end
	if verbose then
		print(`Found {#sourceFiles} file(s) to format.`)
	end

	for _, sourcePath in sourceFiles do
		const target = path.format(sourcePath)

		if verbose then
			print(`Trying to format {target}`)
		end

		const read, source = pcall(fs.readFileToString, sourcePath)
		if not read then
			if verbose then
				print(`Failed to read {target}`)
			end
			table.insert(failed, `{target}: {source}`)
			continue
		end

		const ok, formatted = pcall(format.formatSource, source, options)
		if not ok then
			if verbose then
				print(`Failed to format {target}`)
			end
			table.insert(failed, `{target}: {formatted}`)
			continue
		end

		if formatted ~= source then
			table.insert(needsFormatting, target)
			if not check then
				fs.writeStringToFile(sourcePath, formatted)
				if verbose then
					print(`Formatted {target}`)
				end
			end
		end
	end

	if verbose then
		if check then
			print(`Checked {#sourceFiles} file(s).`)
			if #needsFormatting == 0 then
				print(`All {#sourceFiles} file(s) were formatted properly.`)
			else
				print(`{#needsFormatting} file(s) were not formatted properly.`)
			end
		else
			print(`Formatted {#needsFormatting} of {#sourceFiles} file(s).`)
		end
	end

	if check and #needsFormatting > 0 then
		print(`\n{#needsFormatting} file(s) not formatted:\n\t- {table.concat(needsFormatting, "\n\t- ")}`)
	end

	if #failed > 0 then
		print(`\n{#failed} file(s) could not be formatted:\n\t- {table.concat(failed, "\n\t- ")}`)
	end

	if #failed > 0 or (check and #needsFormatting > 0) then
		process.exit(1)
	end
end

main(...)

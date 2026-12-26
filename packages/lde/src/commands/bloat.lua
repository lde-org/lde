const ansi = require("ansi")
const tui = require("tui")
const env = require("env")
const fs = require("fs")
const path = require("path")

const measure = require("lde-core.compile.measure")
const console = require("lde-core.base.console")
const project = require("lde.util.project")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const verbosity = require("lde-core.base.verbosity")
const prompt = require("lde.util.prompt")

const format = tui.format

--- The largest packages have a color, in the bar and in the list.
const COLORS = { "blue", "green", "yellow", "magenta", "cyan" } ---@type ansi.Style[]
const BAR_WIDTH = 60
const VIEW_HEIGHT = 15

---@param bytes number
---@param total number
---@return string
local function share(bytes, total)
	const percent = total > 0 and bytes / total * 100 or 0
	return (percent >= 10 and "%3.0f%%" or "%3.1f%%"):format(percent)
end

---@param entry lde.bloat.Entry
---@param file lde.bloat.File
local function displayName(entry, file)
	const prefix = entry.name .. "."
	if file.name:sub(1, #prefix) == prefix then
		return file.name:sub(#prefix + 1)
	end
	if file.name == entry.name then
		return file.kind == "native" and file.name or "init.lua"
	end
	return file.name
end

--- Which part of the whole each package is.
---@param report lde.bloat.Report
local function bar(report)
	const parts = {} ---@type string[]
	local used = 0
	for index, color in ipairs(COLORS) do
		const entry = report.entries[index]
		if not entry then break end
		-- One character at least, so that each color shows up.
		const width = math.min(BAR_WIDTH - used, math.max(1, math.floor(entry.bytes / report.totalBytes * BAR_WIDTH)))
		parts[index] = ansi.colorize(color, ("█"):rep(width))
		used += width
	end
	return table.concat(parts) .. ansi.colorize("gray", ("█"):rep(BAR_WIDTH - used))
end

---@param report lde.bloat.Report
---@param binaryPath string?
---@param binaryBytes number?
local function printSummary(report, binaryPath, binaryBytes)
	const files = { console.count(report.luaFiles, "Lua file") } ---@type string[]
	if report.nativeFiles > 0 then
		files[1] ..= " " .. format.bytes(report.luaBytes)
		files[2] = console.count(report.nativeFiles, "native file") .. " " .. format.bytes(report.nativeBytes)
	end
	const rows = { {
		ansi.colorize("bold", report.rootName), format.bytes(report.totalBytes),
		ansi.colorize("gray", table.concat(files, ", ")),
	} }
	if binaryPath and binaryBytes and binaryBytes > 0 then
		const runtime = binaryBytes - report.totalBytes
		rows[2] = {
			console.path(binaryPath), format.bytes(binaryBytes),
			runtime > 0 and ansi.colorize("gray", format.bytes(runtime) .. " of it is LuaJIT") or "",
		}
	end
	console.table(rows)
	print("\n" .. bar(report) .. "\n")
end

---@param report lde.bloat.Report
---@param isExpanded fun(index: integer): boolean
---@return { entry: integer, text: string }[]
local function listRows(report, isExpanded)
	local width = 0
	for _, entry in ipairs(report.entries) do
		width = math.max(width, ansi.width(entry.name))
		for _, file in ipairs(entry.files) do width = math.max(width, ansi.width(displayName(entry, file)) + 2) end
	end
	---@param name string
	---@param bytes number
	---@param detail string
	---@param name string
	---@param bytes integer
	---@param detail string
	---@return string
	local function row(name, bytes, detail)
		return ("%s  %10s  %s  %s"):format(ansi.pad(name, width), format.bytes(bytes), share(bytes, report.totalBytes),
			ansi.colorize("gray", detail))
	end

	const rows = {} ---@type { entry: integer, text: string }[]
	for index, entry in ipairs(report.entries) do
		const color = COLORS[index] or "gray"
		rows[#rows + 1] = {
			entry = index,
			text = ansi.colorize(color, "█") .. " " .. row(entry.name, entry.bytes, entry.isRoot and "your code" or ""),
		}
		if isExpanded(index) then
			for _, file in ipairs(entry.files) do
				const detail = file.kind == "native" and "native" or ""
				rows[#rows + 1] = { entry = index, text = "  " .. row("  " .. displayName(entry, file), file.bytes, detail) }
			end
		end
	end
	return rows
end

--- Enter shows the files of a package.
---@param report lde.bloat.Report
local function browse(report)
	const expanded = {} ---@type table<integer, boolean>
	local function rows() return listRows(report, index -> expanded[index] == true) end
	local shown = rows()
	tui.list({
		terminal = prompt.terminal,
		height = VIEW_HEIGHT,
		count = function() return #shown end,
		line = function(index) return assert(shown[index]).text end,
		footer = "enter to show or hide files, esc to leave",
		onEnter = function(index)
			const entry = assert(shown[index]).entry
			expanded[entry] = not expanded[entry]
			shown = rows()
			return true
		end,
	})
end

---@param report lde.bloat.Report
---@param binaryPath string?
---@param binaryBytes number?
---@return string
local function toJson(report, binaryPath, binaryBytes)
	const entries = {} ---@type { name: string, bytes: number, isRoot: boolean, files: lde.bloat.File[] }[]
	for index, entry in ipairs(report.entries) do
		entries[index] = { name = entry.name, bytes = entry.bytes, isRoot = entry.isRoot, files = entry.files }
	end
	return json.encode({
		name = report.rootName,
		totalBytes = report.totalBytes,
		luaFiles = report.luaFiles,
		luaBytes = report.luaBytes,
		nativeFiles = report.nativeFiles,
		nativeBytes = report.nativeBytes,
		entries = entries,
		binary = binaryPath,
		binaryBytes = binaryBytes,
		overheadBytes = binaryBytes and binaryBytes - report.totalBytes or nil,
	})
end

--- An option whose value may be left out.
---@param args clap.Args
---@param name string
---@return boolean isGiven
---@return string? value
local function takeOptional(args, name)
	const value = args:option(name)
	return value ~= nil or args:flag(name), value
end

---@param pkg lde.Package
---@param chosen string?
---@return string file
---@return number bytes
local function findBinary(pkg, chosen)
	const default = path.join(pkg:getDir(), pkg:getName()) .. (jit.os == "Windows" and ".exe" or "")
	const file = chosen and path.resolve(env.cwd(), chosen) or default
	const stat = fs.stat(file)
	if not stat then
		errors.raise("Binary not found: " .. file, {
			hint = "Run `lde compile` first, or pass the path: lde bloat --binary <path>",
		})
	end ---@cast stat -nil
	return file, tonumber(stat.size) or 0
end

---@param args clap.Args
local function run(args)
	const hasBinary, chosenBinary = takeOptional(args, "binary")
	const isJson, jsonFile = takeOptional(args, "json")
	const pkg = project.open()
	if isJson and not jsonFile then verbosity.isVerbose, verbosity.isQuiet = false, true end

	const report = measure(pkg)
	local binary, binaryBytes ---@type string?, number?
	if hasBinary then binary, binaryBytes = findBinary(pkg, chosenBinary) end

	if jsonFile then
		const file = path.resolve(env.cwd(), jsonFile)
		if not fs.write(file, toJson(report, binary, binaryBytes)) then errors.raise("Failed to write report: " .. file) end
		console.success("Wrote " .. console.path(file))
	elseif isJson then
		io.write(toJson(report, binary, binaryBytes))
	elseif #report.entries == 0 then
		console.warning("Nothing was bundled, as target/ has no Lua modules. Is there code in src/?")
	else
		printSummary(report, binary, binaryBytes)
		if prompt.isInteractive then return browse(report) end
		for _, row in ipairs(listRows(report, || -> true)) do print((row.text:gsub("%s+$", ""))) end
	end
end

---@type lde.Command
return {
	name = "bloat",
	usage = "lde bloat [--binary [<path>]] [--json [<path>]]",
	summary = "Show what takes the space",
	description = "Build the project and show what makes up the compiled bundle: a proportional bar and per-dependency, per-file sizes as a percentage of the total. Interactive in a terminal (↑/↓ select, enter expands a dependency).",
	options = {
		{
			name = "--binary", value = "path",
			text = "Also show the LuaJIT runtime share against a compiled executable (default: ./<name> from a previous lde compile)",
		},
		{ name = "--json", value = "path", text = "Print the report as JSON (default: stdout; a path writes to that file)" },
	},
	run = run,
}

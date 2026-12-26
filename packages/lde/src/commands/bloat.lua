const ansi = require("ansi")
const tui = require("tui")
const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")

const measure = require("lde-core.bundle.bloat")
const console = require("lde-core.base.console")
const Package = require("lde-core.package")
const errors = require("lde-core.base.error")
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
local function jsonReport(report, binaryPath, binaryBytes)
	const payload = {
		name = report.rootName,
		totalBytes = report.totalBytes,
		luaFiles = report.luaFiles,
		luaBytes = report.luaBytes,
		nativeFiles = report.nativeFiles,
		nativeBytes = report.nativeBytes,
		entries = {},
	}
	if binaryBytes ~= nil then
		payload.binary = binaryPath
		payload.binaryBytes = binaryBytes
		payload.overheadBytes = binaryBytes - report.totalBytes
	end
	for _, entry in ipairs(report.entries) do
		const e = { name = entry.name, bytes = entry.bytes, isRoot = entry.isRoot, files = {} }
		for _, file in ipairs(entry.files) do
			e.files[#e.files + 1] = { name = file.name, kind = file.kind, bytes = file.bytes }
		end
		payload.entries[#payload.entries + 1] = e
	end
	return json.encode(payload)
end

---@param args clap.Args
local function bloat(args)
	-- --binary/--json take an optional value: a bare flag gives the default, a value overrides.
	local binaryPath = args:option("binary")
	if not binaryPath and args:flag("binary") then
		binaryPath = ""
	end

	local jsonPath = args:option("json")
	if not jsonPath and args:flag("json") then
		jsonPath = ""
	end

	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	if jsonPath == "" then verbosity.isVerbose, verbosity.isQuiet = false, true end
	const report = measure(pkg)

	local resolvedBinary
	local binaryBytes
	if binaryPath ~= nil then
		local candidate
		if binaryPath == "" then
			candidate = path.join(pkg:getDir(), pkg:getName())
			if jit.os == "Windows" then candidate = candidate .. ".exe" end
		else
			candidate = path.resolve(env.cwd(), binaryPath)
		end
		const stat = fs.stat(candidate)
		if not stat then
			errors.raise("Binary not found: " .. candidate, {
				hint = "Run `lde compile` first, or pass the path: lde bloat --binary <path>",
			})
		end ---@cast stat -nil
		resolvedBinary = candidate
		binaryBytes = tonumber(stat.size) or 0
	end

	if jsonPath ~= nil then
		local out = jsonReport(report, resolvedBinary, binaryBytes)
		if jsonPath == "" then
			io.write(out)
		else
			local target = path.resolve(env.cwd(), jsonPath)
			if not fs.write(target, out) then
				errors.raise("Failed to write report: " .. target)
			end
			console.success("Wrote " .. console.path(target))
		end
		return
	end

	if #report.entries == 0 then
		console.warning("Nothing was bundled, as target/ has no Lua modules. Is there code in src/?")
		return
	end
	printSummary(report, resolvedBinary, binaryBytes)
	if prompt.isInteractive then
		browse(report)
	else
		for _, row in ipairs(listRows(report, || -> true)) do print((row.text:gsub("%s+$", ""))) end
	end
end

return bloat

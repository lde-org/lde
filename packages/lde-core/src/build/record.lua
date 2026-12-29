--- Remembers what a build used and what it made, and tells when something of that is not the same any more. What the
--- package itself consists of is not in here: see `build.inputs`.
---
--- A text file with a line for each thing: "file", "list" and "tree" as `lde-build.usage` has them, "env" with the name
--- of a variable and a hash, "cc" with the compiler and which one that was, and "out" with the state of a file that was
--- made.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")

const compiler = require("lde-core.native.compiler")
const dirs = require("lde-core.home.dirs")
const stamp = require("lde-core.build.stamp")
const toolchain = require("lde-core.native.toolchain")

const record = {}

const FILE = ".lde-build-record"
const STAMP_FILE = ".lde-build-used-stamp"

--- Of a build which leaves more files than this, only those count that a program can load. It is the source of something
--- like libgit2 then, with thousands of files, and all of them are looked at each time something runs.
const MAX_RESULTS = 300
const LOADED = { lua = true, so = true, dll = true, dylib = true, a = true } ---@type table<string, true>

--- A value may be a secret.
---@param value string | false | nil
---@return string
const hide = value -> value and util.hash(value) or "-"

---@param file string
---@return string
local function getState(file)
	const stat = fs.stat(file)
	return stat and tostring(stat.size) .. "-" .. tostring(stat.modifyTime) or "-"
end

---@class lde.build.Entry
---@field kind string
---@field value string

---@param dir string
---@return lde.build.Entry[]
local function read(dir)
	const entries = {} ---@type lde.build.Entry[]
	for kind, value in (fs.read(path.join(dir, FILE)) or ""):gmatch("(%l+) ([^\n]+)\n") do
		entries[#entries + 1] = { kind = kind, value = value }
	end
	return entries
end

--- What the variables are now which a build has asked for.
---@param dir string
---@return string? # nil if they are the same as then.
function record.findChangedVariables(dir)
	const now, hasChanged = {}, {} ---@type string[], true[]
	for _, entry in ipairs(read(dir)) do
		const name, before = entry.value:match("^(%S+) (%S+)$")
		if entry.kind == "env" and name then
			const value = hide(env.var(name))
			now[#now + 1] = name .. " " .. value
			if value ~= before then hasChanged[1] = true end
		end
	end
	return hasChanged[1] and table.concat(now, "\n") or nil
end

--- The other files a build used, as they are now.
---@param dir string
---@param entries lde.build.Entry[]
---@return lde.Stamp
local function checkFiles(dir, entries)
	const names, listings = {}, {} ---@type string[], string[]
	for _, entry in ipairs(entries) do
		if entry.kind == "file" then
			names[#names + 1] = entry.value
		elseif entry.kind == "list" or entry.kind == "tree" then
			const found = stamp.listTree(entry.value)
			table.sort(found)
			listings[#listings + 1] = table.concat(found, "\n")
			if entry.kind == "tree" then
				for _, name in ipairs(found) do names[#names + 1] = path.join(entry.value, name) end
			end
		end
	end
	return stamp.check(path.join(dir, STAMP_FILE), util.hash(table.concat(listings, "\n\n")), nil, names)
end

--- Looks at the cheap things first.
---@param dir string
---@return boolean hasChanged
---@return lde.Stamp? files # To be written if only times are different.
function record.check(dir)
	const entries = read(dir)
	if #entries == 0 then return false end
	for _, entry in ipairs(entries) do
		if entry.kind == "out" then
			const state, name = entry.value:match("^(%S+) (.*)$")
			if not name or getState(path.join(dir, name)) ~= state then return true end
		elseif entry.kind == "cc" then
			-- Which one is used is not asked again, as that takes longer than all the rest.
			const program, found = entry.value:match("^(.-)\t(.*)$")
			if not program or compiler.describe(program) ~= found then return true end
		end
	end
	if record.findChangedVariables(dir) then return true end
	const files = checkFiles(dir, entries)
	return files.hasChanged, files
end

---@param dir string # Where it was built.
---@param used string? # The file with what the script used.
---@param variables table<string, string | false>
---@param usesCompiler boolean
---@param others string[] # More files.
---@param startedAt integer
---@return boolean isReliable # Whether nothing of it has changed in the meantime.
function record.write(dir, used, variables, usesCompiler, others, startedAt)
	const lines = {} ---@type string[]
	for line in (used and fs.read(used) or ""):gmatch("[^\n]+") do
		-- What was downloaded never changes.
		if not dirs.isShared(line:match("^%l+ (.*)$") or "") then lines[#lines + 1] = line end
	end
	if used then fs.delete(used) end
	for _, file in ipairs(others) do lines[#lines + 1] = "file " .. file end
	for name, value in pairs(variables) do lines[#lines + 1] = "env " .. name .. " " .. hide(value) end
	if usesCompiler then
		const program = toolchain.getCCBin()
		lines[#lines + 1] = "cc " .. program .. "\t" .. compiler.describe(program)
	end
	const made = stamp.listTree(dir)
	for _, name in ipairs(made) do
		const counts = #made <= MAX_RESULTS or LOADED[path.extension(name)]
		if counts and not name:find("\n", 1, true) then lines[#lines + 1] = "out " .. getState(path.join(dir, name)) .. " " .. name end
	end
	fs.delete(path.join(dir, STAMP_FILE))
	fs.write(path.join(dir, FILE), table.concat(lines, "\n") .. "\n")

	const files = checkFiles(dir, read(dir))
	for time in files.text:gmatch("\n%-?%d+ (%-?%d+)[^ \n]* ") do
		if (tonumber(time) or 0) > startedAt then return false end
	end
	stamp.write(files)
	return true
end

return record

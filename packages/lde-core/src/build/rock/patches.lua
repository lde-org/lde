--- Applies the patches of a rockspec, which are in the format of `diff -u`.
const fs = require("fs")
const path = require("path")

const bounds = require("lde-core.build.rock.bounds")

--- One change: which lines are expected, and what comes there instead.
---@class lde.build.Hunk
---@field at integer # The line it was made for.
---@field old string[]
---@field new string[]

---@param text string
---@return string[]
local function toLines(text)
	const lines = {} ---@type string[]
	for line in (text:gsub("\r\n", "\n") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
	-- What follows the last end of a line is no line.
	if lines[#lines] == "" then lines[#lines] = nil end
	return lines
end

---@param text string
---@return table<string, lde.build.Hunk[]> # By file. "/dev/null" stands for none.
---@return string[] files # In their order.
local function parse(text)
	const byFile, files = {}, {} ---@type table<string, lde.build.Hunk[]>, string[]
	local hunk ---@type lde.build.Hunk?
	local missingOld, missingNew = 0, 0
	local before = ""
	for _, line in ipairs(toLines(text)) do
		if hunk and (missingOld > 0 or missingNew > 0) then
			const kind, content = line:sub(1, 1), line:sub(2)
			if kind ~= "+" and kind ~= "\\" then
				hunk.old[#hunk.old + 1] = content
				missingOld -= 1
			end
			if kind ~= "-" and kind ~= "\\" then
				hunk.new[#hunk.new + 1] = content
				missingNew -= 1
			end
		elseif line:find("^%-%-%- ") then
			before = line:match("^%-%-%- ([^\t]+)") or ""
		elseif line:find("^%+%+%+ ") then
			const after = line:match("^%+%+%+ ([^\t]+)") or ""
			-- The first directory is the one that was compared.
			const file = (after:find("^/dev/null") and before or after):gsub("%s+$", ""):gsub("^[^/]+/", "")
			files[#files + 1] = file
			byFile[file] = byFile[file] or {}
		else
			const at, oldCount, newCount = line:match("^@@ %-(%d+),?(%d*) %+%d+,?(%d*) @@")
			const hunks = byFile[files[#files] or ""]
			if at and hunks then
				hunk = { at = tonumber(at) or 1, old = {}, new = {} }
				hunks[#hunks + 1] = hunk
				missingOld, missingNew = tonumber(oldCount) or 1, tonumber(newCount) or 1
			end
		end
	end
	return byFile, files
end

---@param lines string[]
---@param wanted string[]
---@param at integer
---@return boolean
local function isAt(lines, wanted, at)
	for index, line in ipairs(wanted) do
		if (lines[at + index - 1] or ""):gsub("%s+$", "") ~= line:gsub("%s+$", "") then return false end
	end
	return at >= 1
end

--- Where the old lines are now, as close as possible to where they were.
---@param lines string[]
---@param hunk lde.build.Hunk
---@param shift integer
---@return integer?
local function find(lines, hunk, shift)
	const start = math.max(hunk.at + shift, 1)
	for distance = 0, #lines do
		if isAt(lines, hunk.old, start + distance) then return start + distance end
		if isAt(lines, hunk.old, start - distance) then return start - distance end
	end
	return nil
end

const patches = {}

---@param dir string
---@param text string
---@return string? err
function patches.apply(dir, text)
	const byFile, files = parse(text)
	for _, file in ipairs(files) do
		const place = path.normalize(path.join(dir, file))
		if place:sub(1, #dir) ~= dir then return "it changes " .. file .. ", which is not in the rock" end
		const lines = toLines(fs.read(place) or "")
		local shift = 0
		for _, hunk in ipairs(byFile[file] or {}) do
			const at = #hunk.old == 0 and #lines == 0 and 1 or find(lines, hunk, shift)
			if not at then return "it does not fit to " .. file end
			const changed = { unpack(lines, 1, at - 1) } ---@type string[]
			for _, line in ipairs(hunk.new) do changed[#changed + 1] = line end
			for index = at + #hunk.old, #lines do changed[#changed + 1] = assert(lines[index]) end
			for index = 1, math.max(#lines, #changed) do lines[index] = changed[index] --[[@as string]] end
			shift = at - hunk.at + #hunk.new - #hunk.old
		end
		fs.mkdirAll(path.dirname(place))
		if not fs.write(place, table.concat(lines, "\n") .. "\n") then return "cannot write " .. file end
	end
	return nil
end

--- Changes a copy of the source as the rockspec says.
---@param dir string
---@param build { patches: table<string, string>?, extra_files: table<string, string>? }
---@return string? err
function patches.prepare(dir, build)
	for name, text in pairs(build.extra_files or {}) do
		if not bounds.isBelow(name) then return "it writes " .. name .. ", which is not in the rock" end
		fs.mkdirAll(path.dirname(path.join(dir, name)))
		fs.write(path.join(dir, name), text)
	end
	const names = {} ---@type string[]
	for name in pairs(build.patches or {}) do names[#names + 1] = name end
	table.sort(names)
	for _, name in ipairs(names) do
		const err = patches.apply(dir, assert(build.patches?.[name]))
		if err then return "Cannot apply " .. name .. ": " .. err end
	end
	return nil
end

return patches

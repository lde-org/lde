--- Remembers the files something was made from, to know whether it has to be made again.
---
--- A stamp is a text file: its version and key, the size, times and name of each file, an empty line, and the hash of
--- each file. As long as nothing was touched, its first part is what a new stamp would begin with, so nothing is
--- parsed and no file is read: this runs at every `lde run`.
const buffer = require("string.buffer")
const fs = require("fs")
const path = require("path")
const util = require("util")

const stamp = {}

const VERSION = "4"

---@class lde.Stamp
---@field file string
---@field text string
---@field hasChanged boolean
---@field isOutdated boolean # Nothing has changed, but writing it makes the next check faster.

---@param into string[]
---@param root string
---@param folder string # Below the root, "" for the root itself.
local function addFiles(into, root, folder)
	const entries = fs.readdir(folder == "" and root or path.join(root, folder))
	if not entries then return end
	for entry in entries do
		const name = folder == "" and entry.name or folder .. "/" .. entry.name
		if entry.type == "dir" or (entry.type ~= "file" and fs.isdir(path.join(root, name))) then
			addFiles(into, root, name)
		else
			into[#into + 1] = name
		end
	end
end

--- The names of all files in a folder, as `check` wants them.
---@param root string
---@param folder string
---@return string[]
function stamp.listFiles(root, folder)
	const names = {} ---@type string[]
	addFiles(names, root, folder)
	return names
end

--- The same for a directory with more than sources: without what is hidden, and what lde and others install there. Links
--- count as files, as they may lead in a circle.
---@param root string
---@return string[]
function stamp.listTree(root)
	const names = {} ---@type string[]
	---@param folder string
	local function add(folder)
		for entry in fs.readdir(folder == "" and root or path.join(root, folder)) or || -> nil do
			const name = folder == "" and entry.name or folder .. "/" .. entry.name
			const isForeign = entry.name:sub(1, 1) == "." or folder == "" and (entry.name == "target" or entry.name == "node_modules")
			if not isForeign and not entry.name:find("%.lde%-old$") then
				if entry.type == "dir" then add(name) else names[#names + 1] = name end
			end
		end
	end
	if fs.isdir(root) then add("") end
	return names
end

--- What does not exist is something else than an empty file.
---@param file string
---@return string
local function hashOf(file)
	const content = fs.read(file)
	return content and util.hash(content) or fs.isdir(file) and "directory" or "-"
end

---@param text string
---@return table<string, { state: string, hash: string }> files
---@return integer count
local function parse(text)
	const files = {} ---@type table<string, { state: string, hash: string }>
	local count = 0
	const listing, hashes = text:match("^[^\n]*\n(.-)\n\n(.*)$")
	if not listing then return files, 0 end
	const nextHash = hashes:gmatch("[^\n]+")
	for state, name in listing:gmatch("([^\n ]+ [^\n ]+) ([^\n]+)") do
		files[name] = { state = state, hash = nextHash() or "" }
		count += 1
	end
	return files, count
end

--- Compares files with those of the stamp.
---@param file string # Of the stamp.
---@param key string # Whatever else matters. One line.
---@param root string? # nil if the names are absolute.
---@param names string[] # Below the root. One that does not exist counts as well.
---@return lde.Stamp
function stamp.check(file, key, root, names)
	const startedAt = os.time()
	const states = {} ---@type string[]
	const listing = buffer.new():put(VERSION, " ", key, "\n")
	local hasRecent = false
	for index, name in ipairs(names) do
		const stat = fs.stat(root and path.join(root, name) or name)
		local size, time = -1, 0 ---@type number, number | string
		if stat then
			size, time = tonumber(stat.size) or 0, tonumber(stat.modifyTime) or 0
			-- It may change again within the same second, which its time would not show.
			if math.max(time, stat.changeTime or 0) >= startedAt then
				hasRecent, time = true, -1
			elseif stat.changeTime then
				-- Another file may have been put there with the time and the size of the old one.
				time = ("%d/%.6f"):format(time, stat.changeTime)
			end
		end
		const state = size .. " " .. time
		states[index] = state
		listing:put(state, " ", name, "\n")
	end
	const head = listing:put("\n"):tostring()

	const stored = fs.read(file) or ""
	if not hasRecent and stored:sub(1, #head) == head then
		return { file = file, text = stored, hasChanged = false, isOutdated = false }
	end

	const known, count = parse(stored)
	local hasChanged = count ~= #names or stored:match("^[^\n]*") ~= VERSION .. " " .. key
	const text = buffer.new():put(head)
	for index, name in ipairs(names) do
		const old = known[name]
		const state = states[index] or ""
		local hash = old and old.state == state and state:sub(-3) ~= " -1" and old.hash or nil
		if not hash then
			hash = hashOf(root and path.join(root, name) or name)
			hasChanged = hasChanged or not old or old.hash ~= hash
		end
		text:put(hash, "\n")
	end
	const current = text:tostring()
	return { file = file, text = current, hasChanged = hasChanged, isOutdated = current ~= stored }
end

--- Keeps what `check` found.
---@param current lde.Stamp
function stamp.write(current)
	fs.write(current.file, current.text)
end

return stamp

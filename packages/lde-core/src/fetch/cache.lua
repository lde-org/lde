--- Directories which hold what was downloaded or cloned. Many processes of lde share them, and each of them can
--- be killed at any time. So a directory is filled under a name of its own, gets its marker, and only then the
--- name under which it is looked for. One without the marker is never used.
const fs = require("fs")
const path = require("path")

const lock = require("lde-core.base.lock")
const system = require("util.system")

const MARKER = ".lde-complete"

--- Older versions of lde wrote no version. Their clones may have the files of another commit, and some directories have
--- nothing but the marker.
const VERSION = "2"

const MOVE_ATTEMPTS, MOVE_WAIT_MILLISECONDS = 100, 20

const cache = {}

---@param dir string
---@return boolean
local function hasFiles(dir)
	for entry in fs.readdir(dir) or || -> nil do
		if entry.name ~= MARKER then return true end
	end
	return false
end

---@param dir string
---@return boolean
function cache.isComplete(dir)
	const version = fs.read(path.join(dir, MARKER))
	return version == VERSION or version ~= nil and not fs.exists(path.join(dir, ".git")) and hasFiles(dir)
end

--- When the last file of it was written. None if it is no directory of the cache.
---@param dir string
---@return number?
function cache.getTime(dir)
	return fs.stat(path.join(dir, MARKER))?.modifyTime
end

--- On Windows a virus scanner may hold what is new for a moment, which can not be renamed then.
---@param from string
---@param to string
---@return string? err
function cache.move(from, to)
	local err
	for _ = 1, MOVE_ATTEMPTS do
		local isMoved
		isMoved, err = fs.move(from, to)
		if isMoved then return nil end
		if jit.os ~= "Windows" then break end
		system.sleep(MOVE_WAIT_MILLISECONDS)
	end
	return tostring(err)
end

--- The lock is there for a directory which is not complete: only one process may replace it.
---@param staged string
---@param dir string
---@return boolean
local function moveIntoPlace(staged, dir)
	const held = lock(dir)
	local isThere = cache.isComplete(dir)
	if not isThere then
		fs.rmdir(dir)
		isThere = cache.move(staged, dir) == nil
	end
	held:unlock()
	return isThere
end

--- Gives a directory its name, once everything is in it. If another process is faster, what it made is used.
---@param staged string
---@param dir string
---@return boolean isDone
function cache.publish(staged, dir)
	return fs.write(path.join(staged, MARKER), VERSION) == true and moveIntoPlace(staged, dir)
end

---@param dir string
---@param fill fun(staged: string): boolean?, string? # Writes everything into the directory it is given.
---@return boolean? isDone
---@return string? err
function cache.create(dir, fill)
	const staged = dir .. ".tmp" .. system.uniqueSuffix()
	fs.mkdirAll(staged)
	local isDone, err = fill(staged)
	if isDone and not hasFiles(staged) then isDone, err = nil, "there is nothing in it" end
	if isDone and not cache.publish(staged, dir) then isDone, err = nil, "failed to move it to " .. dir end
	fs.rmdir(staged)
	return isDone, err
end

--- Whoever reads the file meanwhile sees either all of the old content or all of the new one.
---@param file string
---@param content string
function cache.write(file, content)
	fs.mkdirAll(path.dirname(file))
	const staged = file .. ".tmp" .. system.uniqueSuffix()
	if fs.write(staged, content) and fs.move(staged, file) then return end
	fs.delete(staged)
end

return cache

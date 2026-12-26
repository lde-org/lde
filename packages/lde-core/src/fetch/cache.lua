--- Directories which hold what was downloaded or cloned. Many processes of lde share them, and each of them can
--- be killed at any time. So a directory is filled under a name of its own, gets its marker, and only then the
--- name under which it is looked for. One without the marker is never used.
const fs = require("fs")
const path = require("path")

const lock = require("lde-core.base.lock")
const uniqueSuffix = require("util.system").uniqueSuffix

const MARKER = ".lde-complete"

--- Older versions of lde wrote no version. Their clones may have the files of another commit.
const VERSION = "2"

const cache = {}

---@param dir string
---@return boolean
function cache.isComplete(dir)
	const version = fs.read(path.join(dir, MARKER))
	return version == VERSION or version ~= nil and not fs.exists(path.join(dir, ".git"))
end

--- When the last file of it was written. None if it is no directory of the cache.
---@param dir string
---@return number?
function cache.getTime(dir)
	return fs.stat(path.join(dir, MARKER))?.modifyTime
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
		isThere = fs.move(staged, dir)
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
	const staged = dir .. ".tmp" .. uniqueSuffix()
	fs.mkdirAll(staged)
	local isDone, err = fill(staged)
	if isDone and not cache.publish(staged, dir) then isDone, err = nil, "failed to move it to " .. dir end
	fs.rmdir(staged)
	return isDone, err
end

--- Whoever reads the file meanwhile sees either all of the old content or all of the new one.
---@param file string
---@param content string
function cache.write(file, content)
	fs.mkdirAll(path.dirname(file))
	const staged = file .. ".tmp" .. uniqueSuffix()
	if fs.write(staged, content) and fs.move(staged, file) then return end
	fs.delete(staged)
end

return cache

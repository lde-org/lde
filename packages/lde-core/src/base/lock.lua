--- Keeps other processes of lde away from a directory which is written.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")

--- Most only take a moment, and nobody needs to know.
const QUIET_SECONDS = 1

---@param dir string # Does not have to exist.
---@return fs.Lock
local function lock(dir)
	fs.mkdirAll(path.dirname(dir))
	-- lde 0.11 made a directory of the lock, and left it there when it was killed.
	if fs.isdir(dir .. ".lock") then fs.rmdir(dir .. ".lock") end
	const quick = fs.lock(dir, { timeout = QUIET_SECONDS })
	if quick then return quick end

	const activity = require("lde-core.base.progress").start("Waiting for another lde", { info = path.basename(dir) })
	const held, err = fs.lock(dir)
	activity:finish()
	if not held then errors.raise(err or "cannot lock " .. dir) end
	return held
end

return lock

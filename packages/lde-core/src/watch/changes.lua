--- Collects which files have changed.
const fs = require("fs")
const path = require("path")

const console = require("lde-core.base.console")
const sleep = require("util.system").sleep

const POLL_MILLISECONDS = 50

--- An editor may write a file in several steps, which are one change.
const SETTLE_MILLISECONDS = 30

---@class lde.watch.Changes
---@field private watchers fs.Watcher[]
---@field private files string[] # Absolute.
const Changes = {}
Changes.__index = Changes

---@param dirs { dir: string, recursive: boolean }[]
---@return lde.watch.Changes? # Nothing if there is nothing to watch.
function Changes.new(dirs)
	const watchers, files = {}, {} ---@type fs.Watcher[], string[]
	for _, entry in ipairs(dirs) do
		const watcher = fs.isdir(entry.dir) and fs.watch(entry.dir, function(_, name)
			if name and name ~= "" then files[#files + 1] = path.join(entry.dir, name) end
		end, { recursive = entry.recursive })
		if watcher then
			watchers[#watchers + 1] = watcher
		else
			console.warning("Cannot watch " .. console.path(entry.dir))
		end
	end
	if #watchers == 0 then return nil end
	return setmetatable({ watchers = watchers, files = files }, Changes)
end

--- Looks for new changes. Forgets those which do not matter.
---@param matters fun(file: string): boolean
---@return boolean hasAny
function Changes:check(matters)
	for _, watcher in ipairs(self.watchers) do watcher.poll() end
	for index = #self.files, 1, -1 do
		if not matters(assert(self.files[index])) then table.remove(self.files, index) end
	end
	return #self.files > 0
end

--- Waits until something changes.
---@return string[]
function Changes:take()
	const all = || -> true
	while not self:check(all) do sleep(POLL_MILLISECONDS) end
	sleep(SETTLE_MILLISECONDS)
	return self:forget()
end

--- All changes until now are dealt with.
---@return string[] files # What has changed.
function Changes:forget()
	self:check(|| -> true)
	const files = {} ---@type string[]
	for index, file in ipairs(self.files) do files[index], self.files[index] = file, nil end
	return files
end

return Changes

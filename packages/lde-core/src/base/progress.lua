--- Shows what takes a while: downloads, builds, a whole install. There is one display, so that things
--- which happen at the same time share it. What is quick is never shown.
---
--- It is drawn on stderr. With --verbose nothing moves, as the output of builds runs in between: there
--- everything that was done leaves a line behind.
const ansi = require("ansi")
const format = require("tui.format")
const Progress = require("tui.progress")
const Terminal = require("tui.terminal")

const verbosity = require("lde-core.base.verbosity")

const progress = {}

local display ---@type tui.Progress?

---@return tui.Progress
local function open()
	const current = display or Progress.new(Terminal.new("stderr"))
	display = current
	return current
end

local function closeIfEmpty()
	if display and #display.tasks == 0 and not display.summary then
		display:close()
		display = nil
	end
end

--- Something lde is busy with.
---@class lde.Activity
---@field private label string
---@field private task tui.Task?
---@field private startedAt number
const Activity = {}
Activity.__index = Activity

---@param label string # "openssl", or "Downloading LuaJIT"
---@param state tui.TaskState?
---@return lde.Activity
function progress.start(label, state)
	const isShown = not verbosity.isQuiet and not verbosity.isVerbose
	return setmetatable({
		label = label, startedAt = progress.now(), task = isShown and open():add(label, state) or nil,
	}, Activity)
end

---@param state tui.TaskState
function Activity:update(state)
	if self.task and display then display:update(self.task, state) end
end

--- What curl calls during a download.
---@return fun(total: number, received: number)
function Activity:onDownload()
	return function(total, received)
		self:update({ done = tonumber(received), total = total > 0 and tonumber(total) or nil, isBytes = true })
	end
end

--- Takes it off the display.
---@param message string? # What was done, for --verbose: "Downloaded LuaJIT".
function Activity:finish(message)
	if self.task and display then
		display:remove(self.task)
		self.task = nil
		closeIfEmpty()
	elseif message and verbosity.isVerbose then
		io.stderr:write(ansi.colorize("green", "✓"), " ", message, "  ",
			ansi.colorize("gray", format.duration(progress.now() - self.startedAt)), "\n")
	end
end

--- Shows how far everything is, below the single activities. Nothing takes it away.
---@param label string?
---@param done number?
---@param total number?
function progress.summarize(label, done, total)
	if verbosity.isQuiet or verbosity.isVerbose then return end
	if label then
		open():summarize(label, { done = done, total = total })
	elseif display then
		display.summary = nil
		closeIfEmpty()
	end
end

--- Keeps the display moving while lde waits for something else.
function progress.tick()
	if display then display:tick() end
end

--- Takes everything away, so that something can be printed: an error, say.
function progress.clear()
	if display then display:close() end
	display = nil
end

const clock = Terminal.new("stderr")

--- Seconds, to measure how long something takes.
---@return number
function progress.now()
	return clock:now()
end

return progress

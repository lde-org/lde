--- Shows an install: a line for each package lde is busy with, and how many are done.
const progress = require("lde-core.base.progress")

const display = {}

---@param ctx lde.install.Context
---@param alias string
---@param info string # What happens to it: "downloading", "building".
function display.show(ctx, alias, info)
	const activities = ctx.activities
	if not activities then return end
	if activities[alias] then
		activities[alias]:update({ info = info })
	else
		activities[alias] = progress.start(alias, { info = info })
	end
end

---@param ctx lde.install.Context
---@param alias string
---@param message string? # For --verbose
function display.hide(ctx, alias, message)
	const activity = ctx.activities and ctx.activities[alias]
	if activity then
		activity:finish(message)
		ctx.activities[alias] = nil
	end
end

---@param ctx lde.install.Context
---@param done table<string, boolean> # The packages which are ready.
function display.count(ctx, done)
	if not ctx.activities then return end
	local ready, total = 0, 0
	for _ in pairs(done) do ready += 1 end
	for _ in pairs(ctx.stack) do total += 1 end
	progress.summarize("Installing", ready, total)
end

return display

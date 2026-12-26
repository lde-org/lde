--- Shows an install: a line for each package lde is busy with, and how many are done.
const progress = require("lde-core.base.progress")

const display = {}

---@param node lde.install.Node
---@param info "downloading" | "building"
---@return lde.Activity
function display.show(node, info)
	const activity = node.activity
	if activity then
		activity:update({ info = info })
		return activity
	end
	const started = progress.start(node.alias, { info = info })
	node.activity = started
	return started
end

---@param node lde.install.Node
---@param message string? # For --verbose
function display.hide(node, message)
	if node.activity then node.activity:finish(message) end
	node.activity = nil
end

---@param nodes lde.install.Node[]
function display.count(nodes)
	local ready, total = 0, 0
	for _, node in ipairs(nodes) do
		if node.isWanted then total += 1 end
		if node.state == "done" then ready += 1 end
	end
	progress.summarize("Installing", ready, total)
end

return display

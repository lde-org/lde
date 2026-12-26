const console = require("lde-core.base.console")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const dirs = require("lde-core.home.dirs")

---@param args clap.Args
local function toolUninstall(args)
	const toolName = args:pop()
	if not toolName then
		errors.raise("Usage: lde uninstall <name>")
	end

	local toolsDir = dirs.getToolsDir()

	local candidates
	if jit.os == "Windows" then
		candidates = {
			path.join(toolsDir, toolName .. ".cmd"),
			path.join(toolsDir, toolName)
		}
	else
		candidates = {
			path.join(toolsDir, toolName)
		}
	end

	local removed = false
	for _, wrapperPath in ipairs(candidates) do
		if fs.exists(wrapperPath) then
			if not fs.delete(wrapperPath) then
				errors.raise("Failed to remove wrapper: " .. wrapperPath)
			end
			console.removed(toolName, console.path(wrapperPath))
			removed = true
			break
		end
	end

	if not removed then
		console.warning("The tool '" .. toolName .. "' is not installed")
	end
end

return toolUninstall

const ansi = require("ansi")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.error")
const dirs = require("lde-core.global.dirs")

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
			ansi.printf("{green}Uninstalled tool '%s'", toolName)
			removed = true
			break
		end
	end

	if not removed then
		ansi.printf("{yellow}Tool '%s' is not installed.", toolName)
	end
end

return toolUninstall

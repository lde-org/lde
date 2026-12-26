const fs = require("fs")
const path = require("path")

const console = require("lde-core.base.console")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")

---@param args clap.Args
local function run(args)
	const name = args:pop()
	if not name then errors.raise("Usage: lde uninstall <name>") end ---@cast name -nil

	for _, extension in ipairs(jit.os == "Windows" and { ".cmd", "" } or { "" }) do
		const file = path.join(dirs.getToolsDir(), name .. extension)
		if fs.isfile(file) then
			if not fs.delete(file) then errors.raise("Failed to remove wrapper: " .. file) end
			console.removed(name, console.path(file))
			return
		end
	end
	console.warning("The tool '" .. name .. "' is not installed")
end

---@type lde.Command
return {
	name = "uninstall",
	usage = "lde uninstall <name>",
	summary = "Remove a program",
	description = "Uninstall a tool from PATH.",
	arguments = "<name>  Name of the installed tool",
	run = run,
}

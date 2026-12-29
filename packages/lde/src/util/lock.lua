const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const install = require("lde-core.install")

--- After lde.json was changed. The change itself is good, so it stays if something cannot be reached.
---@param pkg lde.Package
local function lock(pkg)
	const isDone, err = pcall(install.lock, pkg)
	if isDone then return end
	console.warning("The lockfile is not complete: " .. errors.message(err))
	console.hint("Run `lde sync` to complete it.")
end

return lock

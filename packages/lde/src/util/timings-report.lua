--- `--timings`: records what a command spends its time on, and writes that to target/.
const path = require("path")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const timings = require("lde-core.base.timings")

---@param pkg lde.Package
---@param command string
---@param isJson boolean
---@return fun() finish
local function record(pkg, command, isJson)
	timings.begin({ command = command, package = pkg:getName(), version = require("lde-core.base.version") })
	return function()
		const file = path.join(pkg:getModulesDir(), isJson and "timings.json" or "timings.html")
		const write = isJson and timings.writeJSON or timings.writeHTML
		const isWritten, err = write(file)
		if not isWritten then errors.raise("Failed to write the timings: " .. (err or "unknown error")) end
		console.success("Wrote " .. console.path(file), "timings")
	end
end

return record

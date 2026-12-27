--- PATH for the programs of a build.
const env = require("env")
const fs = require("fs")
const path = require("path")

const apple = require("lde-core.native.apple")

const LIBRARIES = { "msys-2.0.dll", "cygwin1.dll" }
const SHELLS = { "sh.exe", "bash.exe" }

---@param dir string
---@param names string[]
---@return boolean
local function hasAny(dir, names)
	for _, name in ipairs(names) do
		if fs.exists(path.join(dir, name)) then return true end
	end
	return false
end

--- Git for Windows has two directories with a shell. The one in `bin` only starts the other one.
---@param dir string
---@return boolean
local function hasUnixTools(dir)
	return hasAny(dir, LIBRARIES) or hasAny(dir, SHELLS) and hasAny(path.join(path.dirname(dir), "usr", "bin"), LIBRARIES)
end

--- On Windows, the tools of Git and Cygwin crash in the sandbox, as they share memory with each other. lde has others.
---@return string
return function()
	if jit.os ~= "Windows" then return apple.getSearchPath() end
	const places = {} ---@type string[]
	for dir in (env.var("PATH") or ""):gmatch("[^;]+") do
		if not hasUnixTools(path.normalize(dir)) then places[#places + 1] = dir end
	end
	return table.concat(places, ";")
end

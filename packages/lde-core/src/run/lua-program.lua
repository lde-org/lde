--- A program `lua`, for whoever looks for one: test suites start others with the Lua that they run in.
const env = require("env")
const fs = require("fs")
const path = require("path")

const dirs = require("lde-core.home.dirs")
const shell = require("lde-core.native.shell")
const system = require("util.system")

--- Another process may be running the file at this moment, so it is replaced as a whole, and only if it differs.
---@param file string
---@param content string
local function writeProgram(file, content)
	if fs.read(file) == content then return end
	const new = file .. ".tmp" .. system.uniqueSuffix()
	fs.write(new, content)
	if jit.os ~= "Windows" then fs.chmod(new, 0x1ed) end -- rwxr-xr-x
	fs.move(new, file)
end

--- It is a script which starts lde. The variable says how it was called: see `run.interpreter`.
---@return string file
return function()
	const directory = path.join(dirs.getDir(), "lua")
	const executable = assert(env.execPath(), "no executable path")
	const file = path.join(directory, "lua")
	fs.mkdirAll(directory)
	-- On Windows, a shell like that of git takes this one.
	writeProgram(file, "#!" .. shell.getShellPath() .. "\nLDE_LUA=\"$0\" exec '" .. executable .. "' --lua \"$@\"\n")
	if jit.os ~= "Windows" then return file end
	writeProgram(file .. ".cmd", '@set "LDE_LUA=%~f0"\r\n@"' .. executable .. '" --lua %*\r\n')
	return file .. ".cmd"
end

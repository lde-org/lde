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

--- Lde itself, with a name by which it knows that it is only Lua now. Makefiles on Windows start that, and no script.
---@param executable string
---@param file string
local function copyProgram(executable, file)
	const own, copy = fs.stat(executable), fs.stat(file)
	if own and copy and own.size == copy.size and copy.modifyTime >= own.modifyTime then return end
	const new = file .. ".tmp" .. system.uniqueSuffix()
	-- One which is running cannot be replaced. That one is as good.
	if not (fs.copy(executable, new) and fs.move(new, file)) then fs.delete(new) end
end

const lua = {}

--- Whether this process was started as `lua`.
---@return boolean
function lua.isRunning()
	const name = path.basename(env.execPath() or ""):lower():gsub("%.exe$", "")
	return name == "lua" or name == "luajit"
end

--- For Windows, where `$(LUA)` has to be a program.
---@return string file
function lua.getExecutable()
	const file = path.join(dirs.getDir(), "lua", "lua.exe")
	fs.mkdirAll(path.dirname(file))
	copyProgram(assert(env.execPath(), "no executable path"), file)
	return file
end

--- It is a script which starts lde. The variable says how it was called: see `run.interpreter`.
---@return string file
function lua.getScript()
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

return lua

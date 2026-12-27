--- What test suites take for an installed Lua: `$(LUA)`, `$(LUA_DIR)` and a plain `lua` on PATH. All of them are lde.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const system = require("util.system")

const builder = require("lde-core.native.builder")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const shell = require("lde-core.native.shell")

---@class lde.testing.Interpreter
---@field executable string
---@field directory string # With `lua`, and with `include` and `lib` of LuaJIT to build C modules.
const Interpreter = {}
Interpreter.__index = Interpreter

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

---@return lde.testing.Interpreter
function Interpreter.prepare()
	const directory = path.join(dirs.getDir(), "lua")
	const executable = assert(env.execPath(), "no executable path")
	fs.mkdirAll(directory)
	writeProgram(path.join(directory, "lua"), "#!" .. shell.getShellPath() .. "\nLDE_LUA=\"$0\" exec '" .. executable .. "' --lua \"$@\"\n")
	if jit.os == "Windows" then
		writeProgram(path.join(directory, "lua.cmd"), '@set "LDE_LUA=%~f0"\r\n@"' .. executable .. '" --lua %*\r\n')
	end

	const luajit, err = builder.get():getLuajitPath()
	if not luajit then errors.raise(err) end
	for _, name in ipairs({ "include", "lib" }) do
		const link = path.join(directory, name)
		if not fs.exists(link) then fs.mklink(path.join(luajit, name), link) end
	end
	return setmetatable({ executable = executable, directory = directory }, Interpreter)
end

--- Replaces the variables which rockspecs use for Lua. No script is started for `$(LUA)`: that would be another
--- one for each shell.
---@param text string
---@return string
function Interpreter:expand(text)
	const variables = { LUA = '"' .. self.executable .. '" --lua', LUA_DIR = self.directory } ---@type table<string, string>
	return (text:gsub("%$%(([%w_]+)%)", variables))
end

--- Runs a Lua file for a package, in its directory.
---@param run lde.testing.ExternalRun
---@param arguments string[] # The file first.
---@return integer exitCode
function Interpreter:run(run, arguments)
	const variables = { LDE_LUA = path.join(self.directory, jit.os == "Windows" and "lua.cmd" or "lua") } ---@type table<string, string>
	for name, value in pairs(run.modules) do variables[name] = value end
	return process.exec(self.executable, { "--lua", unpack(arguments) }, {
		cwd = run.package:getDir(), env = variables, stdout = "inherit", stderr = "inherit",
	}) or 1
end

return Interpreter

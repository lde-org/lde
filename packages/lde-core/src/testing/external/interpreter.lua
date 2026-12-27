--- What test suites take for an installed Lua: `$(LUA)`, `$(LUA_DIR)` and a plain `lua` on PATH. All of them are lde.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")

const builder = require("lde-core.native.builder")
const errors = require("lde-core.base.error")
const getLuaProgram = require("lde-core.run.lua-program")
const shims = require("lde-core.native.shims")
const toolchain = require("lde-core.native.toolchain")

---@class lde.testing.Interpreter
---@field executable string
---@field program string # A script called `lua`, which starts it.
---@field compilers string? # A directory for PATH. What they link finds the functions of Lua in lde.
---@field directory string # With `lua`, and with `include` and `lib` of LuaJIT to build C modules.
const Interpreter = {}
Interpreter.__index = Interpreter

---@return lde.testing.Interpreter
function Interpreter.prepare()
	const program = getLuaProgram()
	const directory = path.dirname(program)
	const luajit, err = builder.get():getLuajitPath()
	if not luajit then errors.raise(err) end
	for _, name in ipairs({ "include", "lib" }) do
		const link = path.join(directory, name)
		if not fs.exists(link) then fs.mklink(path.join(luajit, name), link) end
	end
	return setmetatable({ executable = assert(env.execPath()), program = program, directory = directory,
		compilers = shims.get(luajit, jit.os == "Linux" and "gcc" or toolchain.getCCBin())?.dir }, Interpreter)
end

--- Replaces the variables which rockspecs use for Lua. Both are a single file, as test suites take them for one.
---@param text string
---@return string
function Interpreter:expand(text)
	const variables = { LUA = self.program, LUA_DIR = self.directory } ---@type table<string, string>
	return (text:gsub("%$%(([%w_]+)%)", variables))
end

--- Runs a Lua file for a package, in its directory.
---@param run lde.testing.ExternalRun
---@param arguments string[] # The file first.
---@return integer exitCode
function Interpreter:run(run, arguments)
	const variables = { LDE_LUA = self.program } ---@type table<string, string>
	for name, value in pairs(run.modules) do variables[name] = value end
	-- Some build C modules in their tests. The directory with `lua` comes first, as it has the headers beside it.
	if self.compilers then variables.PATH = self.directory .. ":" .. self.compilers .. ":" .. (env.var("PATH") or "") end
	return process.exec(self.executable, { "--lua", unpack(arguments) }, {
		cwd = run.package:getDir(), env = variables, stdout = "inherit", stderr = "inherit",
	}) or 1
end

return Interpreter

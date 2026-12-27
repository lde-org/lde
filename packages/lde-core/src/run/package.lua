--- Runs a program of a package, which is installed and built already.
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")
const process = require("process")

const getLuaProgram = require("lde-core.run.lua-program")
const isLuaProgram = require("lde-core.run.program")
const runtime = require("lde-core.run.runtime")

const run = {}

---@class lde.RunOptions
---@field args string[]?
---@field env table<string, string>?
---@field cwd string? # The directory of the package by default.
---@field profiling lde.ProfilingOptions?
---@field project lde.Package? # Whose modules it finds after its own: a test runner loads the code of another package.

--- Where the modules of a package are, for `package.path` and `package.cpath`.
---@param package lde.Package
---@return string luaPath
---@return string luaCPath
function run.getLuaPaths(package)
	const dir = package:getModulesDir()
	const extensions = ffi.os == "Windows" ? { "dll" } : ffi.os == "Linux" ? { "so" } : { "so", "dylib" }
	local luaCPath = ""
	for _, extension in ipairs(extensions) do luaCPath ..= path.join(dir, "?." .. extension) .. ";" end
	return path.join(dir, "?.lua") .. ";" .. path.join(dir, "?", "init.lua") .. ";", luaCPath
end

---@param package lde.Package
---@param options lde.RunOptions
---@return lde.ExecuteOptions
local function executeOptions(package, options)
	local luaPath, luaCPath = run.getLuaPaths(package)
	local variables = options.env
	if options.project then
		const more, moreC = run.getLuaPaths(options.project)
		luaPath, luaCPath = luaPath .. more, luaCPath .. moreC
		-- What it starts belongs to that package as well. The default places are where the second ";" is.
		variables = { LUA_PATH = luaPath .. ";", LUA_CPATH = luaCPath .. ";" }
		for name, value in pairs(options.env or {}) do variables[name] = value end
	end
	return {
		luaProgram = getLuaProgram(),
		args = options.args,
		env = variables,
		cwd = options.cwd or package:getDir(),
		packagePath = luaPath,
		packageCPath = luaCPath,
		profiling = options.profiling,
	}
end

--- Runs something else than lde itself: another Lua, or a program which came with a rock.
---@param package lde.Package
---@param program string
---@param arguments string[]
---@param options lde.RunOptions
---@return boolean isDone
---@return string? err
local function runProcess(package, program, arguments, options)
	const luaPath, luaCPath = run.getLuaPaths(package)
	const variables = { LUA_PATH = luaPath, LUA_CPATH = luaCPath } ---@type table<string, string>
	for name, value in pairs(options.env or {}) do variables[name] = value end
	const exitCode, _, err = process.exec(program, arguments, {
		cwd = options.cwd or package:getDir(), env = variables, stdout = "inherit", stderr = "inherit",
	})
	if exitCode == 0 then return true end
	return false, program .. (exitCode and " ended with exit code " .. exitCode or " could not be started: " .. (err or "unknown error"))
end

--- The `engine` in lde.json, if it is not lde itself.
---@param package lde.Package
---@return string?
local function otherEngine(package)
	const engine = package:readConfig().engine
	-- lde was called lpm.
	return engine ~= "lde" and engine ~= "lpm" and engine or nil
end

--- What runs if no file is named.
---@param package lde.Package
---@return string? file
---@return string? err
local function findEntry(package)
	const config = package:readConfig()
	const file = path.join(package:getTargetDir(), (config.bin or "init.lua"):gsub("%.tl$", ".lua") .. "")
	-- A rock may have modules in a directory of the same name.
	if fs.isdir(file) then return path.join(package:getTargetDir(), ".bin", config.bin or "") end
	if config.bin or fs.exists(file) then return file end
	return nil, "Package '" .. config.name .. "' has no runnable entry point (no bin defined — it may be a library)"
end

---@param package lde.Package
---@param file string? # The program of the package by default.
---@param options lde.RunOptions?
---@return boolean isDone
---@return unknown result # What the program returned, or the error.
function run.file(package, file, options)
	const settings = options or {} ---@type lde.RunOptions
	local program, err = file, nil ---@type string?, string?
	if not program then program, err = findEntry(package) end
	if not program then return false, err end

	const isLua, engine = isLuaProgram(program), otherEngine(package)
	if isLua and not engine then return runtime.executeFile(program, executeOptions(package, settings)) end
	if settings.profiling then return false, "Only a Lua program which lde itself runs can be profiled" end
	const args = settings.args or {}
	if isLua and engine then return runProcess(package, engine, { program, unpack(args) }, settings) end
	return runProcess(package, program, args, settings)
end

---@param package lde.Package
---@param code string
---@param args string[]?
---@param variables table<string, string>?
---@param cwd string?
---@return boolean isDone
---@return unknown result
function run.string(package, code, args, variables, cwd)
	const settings = { args = args, env = variables, cwd = cwd } ---@type lde.RunOptions
	const engine = otherEngine(package)
	if engine then return runProcess(package, engine, { "-e", code, unpack(args or {}) }, settings) end
	return runtime.executeString(code, executeOptions(package, settings))
end

--- A state like the one a program of the package runs in. Close it and call `cleanup` when done.
---@param package lde.Package
---@param options lde.ExecuteOptions?
---@return lua.State state
---@return lua.Table globals
---@return fun() cleanup
function run.createState(package, options)
	const luaPath, luaCPath = run.getLuaPaths(package)
	return runtime.createState({
		args = options?.args,
		cwd = options?.cwd,
		env = options?.env,
		globals = options?.globals,
		packagePath = luaPath,
		packageCPath = luaCPath,
	})
end

return run

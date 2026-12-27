--- Programs of the rocks which are installed already, for builds that start them: a compiler for another language, say.
const env = require("env")
const fs = require("fs")
const path = require("path")

const isLuaProgram = require("lde-core.run.program")
const shell = require("lde-core.native.shell")

const programs = {}

const IS_MODULE = { lua = true, tl = true, so = true, dll = true, dylib = true } ---@type table<string, true>

---@param modulesDir string
---@return string
function programs.getDir(modulesDir) return path.join(modulesDir, ".tree", "bin") end

---@param text string
---@return string
local function quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end

---@param dir string
---@param name string
---@param file string # The program.
---@param interpreter string? # If it is a script of Lua.
---@param luaPath string
---@param luaCPath string
local function write(dir, name, file, interpreter, luaPath, luaCPath)
	if jit.os == "Windows" then
		const start = (interpreter and '"' .. interpreter .. '" --lua ' or "") .. '"' .. file .. '"'
		fs.write(path.join(dir, name:gsub("%.%a+$", "") .. ".cmd"),
			-- "%" is a variable there.
			(('@echo off\r\nset "LUA_PATH=%s"\r\nset "LUA_CPATH=%s"\r\n%s'):format(luaPath, luaCPath, start):gsub("%%", "%%%%")) .. " %*\r\n")
		return
	end
	const start = (interpreter and quote(interpreter) .. " " or "") .. quote(file)
	const target = path.join(dir, name)
	fs.write(target, ('#!%s\nLUA_PATH=%s LUA_CPATH=%s exec %s "$@"\n'):format(shell.getShellPath(), quote(luaPath), quote(luaCPath), start))
	fs.chmod(target, 0x1ed) -- rwxr-xr-x
end

--- They are scripts, as a program has to find the modules of its rock. LuaRocks looks for them in this place.
---@param modulesDir string
---@param interpreter string? # By default this lde.
function programs.publish(modulesDir, interpreter)
	const dir = programs.getDir(modulesDir)
	const lua = interpreter or env.execPath() or "lde"
	fs.mkdirAll(dir)
	const luaPath = path.join(modulesDir, "?.lua") .. ";" .. path.join(modulesDir, "?", "init.lua") .. ";;"
	const luaCPath = path.join(modulesDir, jit.os == "Windows" and "?.dll" or "?.so") .. ";;"
	for rock in fs.readdir(modulesDir) or || -> nil do
		const place = path.join(modulesDir, rock.name)
		if rock.type ~= "dir" or not fs.exists(path.join(place, ".lde-built")) then continue end
		for _, folder in ipairs({ place, path.join(place, ".bin") }) do
			for entry in fs.isdir(folder) and fs.readdir(folder) or || -> nil do
				if entry.type ~= "file" or entry.name:sub(1, 1) == "." or IS_MODULE[path.extension(entry.name) or ""] then continue end
				const file = path.join(folder, entry.name)
				write(dir, entry.name, file, isLuaProgram(file) and lua or nil, luaPath, luaCPath)
			end
		end
	end
end

return programs

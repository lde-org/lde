--- Programs of the rocks which are installed already, for builds that start them: a compiler for another language, say.
const fs = require("fs")
const path = require("path")

const isLuaProgram = require("lde-core.run.program")
const shell = require("lde-core.native.shell")

const programs = {}

const IS_MODULE = { lua = true, tl = true, so = true, dll = true, dylib = true } ---@type table<string, true>

---@param modulesDir string
---@return string
function programs.getDir(modulesDir) return path.join(modulesDir, ".luarocks", "bin") end

---@param text string
---@return string
local function quote(text) return "'" .. text:gsub("'", "'\\''") .. "'" end

--- They are scripts, as a program has to find the modules of its rock. LuaRocks looks for them in this place.
---@param modulesDir string
---@param interpreter string
function programs.publish(modulesDir, interpreter)
	const dir = programs.getDir(modulesDir)
	fs.mkdirAll(dir)
	const variables = ("LUA_PATH=%s LUA_CPATH=%s"):format(
		quote(path.join(modulesDir, "?.lua") .. ";" .. path.join(modulesDir, "?", "init.lua") .. ";;"), quote(path.join(modulesDir, "?.so") .. ";;"))
	for rock in fs.readdir(modulesDir) or || -> nil do
		const place = path.join(modulesDir, rock.name)
		if rock.type ~= "dir" or not fs.exists(path.join(place, ".lde-built")) then continue end
		for _, folder in ipairs({ place, path.join(place, ".bin") }) do
			for entry in fs.isdir(folder) and fs.readdir(folder) or || -> nil do
				if entry.type ~= "file" or entry.name:sub(1, 1) == "." or IS_MODULE[path.extension(entry.name) or ""] then continue end
				const file = path.join(folder, entry.name)
				const start = (isLuaProgram(file) and quote(interpreter) .. " " or "") .. quote(file)
				const target = path.join(dir, entry.name)
				fs.write(target, "#!" .. shell.getShellPath() .. "\n" .. variables .. " exec " .. start .. ' "$@"\n')
				fs.chmod(target, 0x1ed) -- rwxr-xr-x
			end
		end
	end
end

return programs

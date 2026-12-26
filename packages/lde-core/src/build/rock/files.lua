--- Copies what a rock consists of to where it is used from.
const fs = require("fs")
const path = require("path")

const files = {}

--- fs.copy may say that it copied something and did not.
---@param from string
---@param to string
---@return boolean
local function copyFile(from, to)
	fs.mkdirAll(path.dirname(to))
	return fs.copy(from, to) and fs.isfile(to)
end

---@param module string
---@return string
local function toPath(module)
	return (module:gsub("%.", path.separator))
end

--- Copies every program out of a `bin` directory which a build system has filled.
---@param from string
---@param to string
function files.copyPrograms(from, to)
	const entries = fs.isdir(from) and fs.readdir(from)
	if not entries then return end
	for entry in entries do
		if entry.type == "file" then fs.copy(path.join(from, entry.name), path.join(to, entry.name)) end
	end
end

--- Teal keeps the types of a module beside it, so a .tl comes along with its .lua.
---@param context lde.build.RockContext
---@return string? err
function files.installModules(context)
	for module, source in pairs(context.rock.files.modules) do
		const from = path.join(context.dir, source)
		local place = toPath(module)
		if path.basename(source) == "init.lua" then
			place = path.join(toPath((module:gsub("(.)%.init$", "%1"))), "init")
		end
		const to = path.join(context.modulesDir, place)
		if not copyFile(from, to .. ".lua") then
			return "Failed to install module source '" .. source .. "' for module '" .. module .. "'"
		end
		for _, extension in ipairs({ ".tl", ".d.tl" }) do
			const types = from:gsub("%.lua$", extension)
			if fs.isfile(types) then fs.copy(types, to .. extension) end
		end
	end
	return nil
end

--- Where an entry of `build.install` goes. A program is named by its key, if it has one. Of a module, the key only
--- says the directory.
---@param key string|integer
---@param source string
---@param isModule boolean
---@return string
local function getPlace(key, source, isModule)
	const name = path.basename(source)
	if type(key) == "number" then return name end ---@cast key string
	return isModule and path.join(path.dirname(toPath(key)), name) or path.normalize(key)
end

--- Copies something which the rockspec lists. The build may have put it there itself.
---@param from string
---@param to string
---@return string? err
local function installFile(from, to)
	if not fs.isfile(from) and fs.isfile(to) or copyFile(from, to) then return nil end
	return "Failed to install '" .. path.basename(from) .. "' from '" .. from .. "'"
end

---@param context lde.build.RockContext
---@param entries table<string|integer, string>
---@param root string
---@param isModule boolean
---@return string? err
local function installEntries(context, entries, root, isModule)
	for key, source in pairs(entries) do
		const to = path.join(root, getPlace(key, source, isModule))
		const err = installFile(path.join(context.dir, source), to)
		if err then return err end
		if not isModule and jit.os ~= "Windows" then fs.chmod(to, tonumber("755", 8) or 0) end
	end
	return nil
end

--- Lua and Teal files, which keep their extension: "tl.tl" is the module "tl".
---@param context lde.build.RockContext
---@return string? err
local function installSources(context)
	for key, source in pairs(context.rock.files.luaFiles) do
		const name = path.basename(source)
		const extension = name:match("%.d%.tl$") or name:match("%.tl$") or name:match("%.lua$")
		if extension then
			const module = type(key) == "string" and key or name:sub(1, -#extension - 1)
			const to = path.join(context.modulesDir, toPath(module) .. extension)
			const err = installFile(path.join(context.dir, source), to)
			if err then return err end
		end
	end
	return nil
end

--- What the rockspec lists in `build.install`. A file that does not exist is an error, as the rock would be
--- incomplete.
---@param context lde.build.RockContext
---@return string? err
function files.installDeclared(context)
	const rock = context.rock
	return installEntries(context, rock.files.libraries, context.modulesDir, true)
		or installSources(context)
		or installEntries(context, rock.files.scripts, context.outputDir, false)
end

--- Whole directories beside the modules, like the pages of the HTML report of luacov.
---@param context lde.build.RockContext
function files.copyDirectories(context)
	for _, dir in ipairs(context.build.copy_directories or {}) do
		const from, to = path.join(context.dir, dir), path.join(context.modulesDir, dir)
		if fs.isdir(from) then
			fs.mkdirAll(to)
			fs.copy(from, to)
		end
	end
end

return files

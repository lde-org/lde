--- Copies what a rock consists of to where it is used from.
const fs = require("fs")
const path = require("path")

const cache = require("lde-core.fetch.cache")
const bounds = require("lde-core.build.rock.bounds")
const dirs = require("lde-core.home.dirs")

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

const files = {}

--- Copies a file to the modules, and notes that it was there.
---@param context lde.build.RockContext
---@param from string
---@param place string # Relative to the modules.
---@return boolean
function files.installModule(context, from, place)
	if not bounds.isBelow(place) then return false end
	const free = bounds.getFree(context.modulesDir, place)
	if not free then return true end
	context.installed[#context.installed + 1] = free
	return copyFile(from, path.join(context.modulesDir, free))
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
		if not bounds.isInside(context.dir, from) or not files.installModule(context, from, place .. ".lua") then
			return "Failed to install module source '" .. source .. "' for module '" .. module .. "'"
		end
		for _, extension in ipairs({ ".tl", ".d.tl" }) do
			const types = from:gsub("%.lua$", extension)
			if fs.isfile(types) then files.installModule(context, types, place .. extension) end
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
---@param context lde.build.RockContext
---@param from string
---@param root string
---@param place string # Below the root.
---@return string? err
local function installFile(context, from, root, place)
	const free = bounds.getFree(root, place)
	if not free then return nil end
	const to = path.join(root, free)
	if not bounds.isBelow(place) or not bounds.isInside(context.dir, from) then return "'" .. from .. "' or where it goes to is outside of the rock" end
	if root == context.modulesDir then context.installed[#context.installed + 1] = free end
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
		local place = getPlace(key, source, isModule)
		-- There may be modules in a directory with the name of the program. See `run.package`.
		if not isModule and fs.isdir(path.join(root, place)) then place = path.join(".bin", place) end
		const to = path.join(root, place)
		const err = installFile(context, path.join(context.dir, source), root, place)
		if err then return err end
		if not isModule and jit.os ~= "Windows" then fs.chmod(to, tonumber("755", 8) or 0) end
	end
	return nil
end

--- Lua and Teal files keep their extension: "tl.tl" is the module "tl". Others, like templates, keep their name.
---@param context lde.build.RockContext
---@return string? err
local function installSources(context)
	for key, source in pairs(context.rock.files.luaFiles) do
		const name = path.basename(source)
		const extension = name:match("%.d%.tl$") or name:match("%.tl$") or name:match("%.lua$")
		const module = type(key) == "string" and key or extension and name:sub(1, -#extension - 1)
		const place = extension and module and toPath(module) .. extension or getPlace(key, source, true)
		const err = installFile(context, path.join(context.dir, source), context.modulesDir, place)
		if err then return err end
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

--- LuaRocks keeps these with what it knows about the rock, where nobody finds them. Beside the modules, those of one rock
--- would replace those of the next, and each program would have them inside.
const NOT_NEEDED = {
	doc = true, docs = true, test = true, tests = true, spec = true, specs = true, example = true, examples = true,
	sample = true, samples = true, man = true, manual = true, benchmark = true, benchmarks = true,
} ---@type table<string, true>

--- Whole directories beside the modules, like the pages of the HTML report of luacov.
---@param context lde.build.RockContext
function files.copyDirectories(context)
	for _, dir in ipairs(context.build.copy_directories or {}) do
		const from, to = path.join(context.dir, dir), path.join(context.modulesDir, dir)
		if bounds.isBelow(dir) and bounds.isInside(context.dir, from) and fs.isdir(from) and not NOT_NEEDED[dir:lower()] then
			context.installed[#context.installed + 1] = dir
			fs.mkdirAll(to)
			fs.copy(from, to)
		end
	end
end

---@param root string
---@param visit fun(file: string)
local function eachFile(root, visit)
	if not fs.isdir(root) then return end
	for file in fs.scan(root, "**") do
		if not fs.isdir(path.join(root, file)) then visit(file) end
	end
end

const NOT_SOURCE = { [".git"] = true, target = true } ---@type table<string, true>

--- Without what a build has left there: before 0.12, they happened in the shared directory.
---@param from string
---@param to string
---@param newest number? # When the source was complete. What is newer is not of it.
---@param root string? # A link may not lead out of it.
---@return boolean
local function copyTree(from, to, newest, root)
	const entries = fs.readdir(from)
	if not entries or not fs.isdir(to) and not fs.mkdir(to) then return false end
	for entry in entries do
		const source, target = path.join(from, entry.name), path.join(to, entry.name)
		local isDone = true
		if NOT_SOURCE[entry.name] then
			-- Neither is needed.
		elseif root and fs.islink(source) and not bounds.isInside(root, source) then
			-- It could be a file of the user, which a program of the rock must not see.
		elseif fs.isdir(source) then
			isDone = copyTree(source, target, newest, root)
		else
			const stat = fs.stat(source)
			-- A link may lead to nowhere.
			if stat and (not newest or stat.modifyTime <= newest) then isDone = fs.copy(source, target) end
		end
		if not isDone then return false end
	end
	return true
end

---@param from string
---@param to string
---@return boolean
function files.copySource(from, to)
	fs.rmdir(to)
	fs.mkdirAll(to)
	return copyTree(from, to, cache.getTime(from), dirs.isShared(from) and from or nil)
end

--- In a tree of LuaRocks, the modules are two directories, and here there is one. They are only there for the build, as
--- whoever looks for files would go in circles.
---@param context lde.build.RockContext
---@param areWanted boolean
local function setTreeLinks(context, areWanted)
	if jit.os == "Windows" then return end
	const tree = path.join(context.modulesDir, ".tree")
	for _, name in ipairs({ "share", "lib" }) do
		const link = path.join(tree, name, "lua", "5.1")
		if fs.islink(link) then fs.delete(link) end
		if areWanted then
			fs.mkdirAll(path.dirname(link))
			fs.mklink(context.modulesDir, link)
		end
	end
end

--- For what a build system installs. LuaRocks takes `lua`, `lib` and `bin`. Some install as if it was the system.
---@param context lde.build.RockContext
function files.createStage(context)
	fs.rmdir(path.dirname(context.stageDir))
	for _, name in ipairs({ "lua", "lib", "bin", "conf" }) do fs.mkdirAll(path.join(context.stageDir, name)) end
	setTreeLinks(context, true)
end

--- LuaRocks installs everything in `lua/` in any case, and many rockspecs name only some of that.
---@param context lde.build.RockContext
function files.installLuaDirectory(context)
	const root = path.join(context.dir, "lua")
	eachFile(root, function(file)
		if not fs.exists(path.join(context.modulesDir, file)) then files.installModule(context, path.join(root, file), file) end
	end)
end

const LIBRARY_EXTENSIONS = { so = true, dll = true, dylib = true } ---@type table<string, true>

---@param context lde.build.RockContext
function files.installStage(context)
	const stage = context.stageDir
	const isDone = {} ---@type table<string, true>
	local count = 0
	---@param folder string
	local function take(folder)
		const root = path.join(stage, folder)
		eachFile(root, function(file)
			const from = path.join(root, file)
			const extension = path.extension(file) or ""
			if isDone[from] or extension == "a" or extension == "la" then return end
			isDone[from] = true
			count += 1
			files.installModule(context, from, file)
		end)
	end
	-- The deeper ones first, as they are in the others.
	for _, folder in ipairs({ path.join("share", "lua", "5.1"), path.join("lib", "lua", "5.1"), path.join("lib64", "lua", "5.1"), "lua", "lib" }) do
		take(folder)
	end
	-- CMake projects put them anywhere.
	if count == 0 then
		eachFile(stage, function(file)
			if LIBRARY_EXTENSIONS[path.extension(file) or ""] then files.installModule(context, path.join(stage, file), path.basename(file)) end
		end)
	end
	files.copyPrograms(path.join(stage, "bin"), context.outputDir)
	setTreeLinks(context, false)
	-- The headers are for the rocks which need this one.
	local isNeeded = false
	for entry in fs.readdir(stage) or || -> nil do
		const place = path.join(stage, entry.name)
		if entry.type ~= "dir" then
			fs.delete(place)
		elseif (entry.name == "include" or entry.name == "conf") and (fs.readdir(place) or || -> nil)() then
			isNeeded = true
		else
			fs.rmdir(place)
		end
	end
	if not isNeeded then fs.rmdir(path.dirname(stage)) end
end

return files

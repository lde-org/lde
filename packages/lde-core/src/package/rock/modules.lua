--- Which files a rockspec wants to have where.
const fs = require("fs")
const path = require("path")

--- What to compile for a module. A rockspec may write a single value for each list.
---@class lde.NativeModule
---@field sources string[]
---@field libraries string[]
---@field libdirs string[]
---@field incdirs string[]
---@field defines string[]

--- The keys of `scripts`, `luaFiles` and `libraries` are names, or numbers for files which keep theirs.
---@class lde.RockFiles
---@field modules table<string, string> # Name to Lua file.
---@field nativeModules table<string, lde.NativeModule>
---@field scripts table<string|integer, string>
---@field luaFiles table<string|integer, string>
---@field libraries table<string|integer, string>

---@alias lde.RockList string | string[] | nil

---@class lde.RockBuild
---@field modules table<string, string | string[] | { sources: lde.RockList, libraries: lde.RockList, libdirs: lde.RockList, incdirs: lde.RockList, defines: lde.RockList }>?
---@field install { bin: table<string|integer, string>?, lua: table<string|integer, string>?, lib: table<string|integer, string>? }?
---@field libraries lde.RockList
---@field libdirs lde.RockList
---@field incdirs lde.RockList
---@field defines lde.RockList

const modules = {}

---@param value lde.RockList
---@param fallback lde.RockList
---@return string[]
local function asList(value, fallback)
	const chosen = value ?? fallback
	if chosen == nil then return {} end
	return type(chosen) == "string" ? { chosen } : chosen
end

---@param files lde.RockFiles
---@param build lde.RockBuild
local function addModules(files, build)
	for name, module in pairs(build.modules or {}) do
		if type(module) == "string" then module = { module } end
		const single = module[1]
		if single and module[2] == nil and path.extension(single) == "lua" then
			files.modules[name] = single
		elseif single or module.sources then
			files.nativeModules[name] = {
				sources = asList(module.sources, module --[[@as string[] ]]),
				libraries = asList(module.libraries, build.libraries),
				libdirs = asList(module.libdirs, build.libdirs),
				incdirs = asList(module.incdirs, build.incdirs),
				defines = asList(module.defines, build.defines),
			}
		end
	end
end

---@param into table<string|integer, string>
---@param from table<string|integer, string>?
local function merge(into, from)
	for name, file in pairs(from or {}) do into[name] = file end
end

---@param build lde.RockBuild?
---@return lde.RockFiles
function modules.collect(build)
	const files = { modules = {}, nativeModules = {}, scripts = {}, luaFiles = {}, libraries = {} } ---@type lde.RockFiles
	if not build then return files end
	addModules(files, build)
	const install = build.install or {}
	merge(files.scripts, install.bin)
	merge(files.luaFiles, install.lua)
	merge(files.libraries, install.lib)
	return files
end

const NOT_SOURCES = { target = true, [".git"] = true, ["build.luarocks"] = true, ["install.lde"] = true } ---@type table<string, true>

---@param files lde.RockFiles
---@param dir string
local function addPrograms(files, dir)
	for _, place in ipairs({ "src/bin", "bin" }) do
		const entries = fs.isdir(path.join(dir, place)) and fs.readdir(path.join(dir, place))
		if entries then
			for entry in entries do
				if entry.type == "file" then files.scripts[#files.scripts + 1] = place .. "/" .. entry.name end
			end
			return
		end
	end
end

--- For a rockspec which lists none: every .lua and .c file is a module, as LuaRocks has it since format 3.0.
---@param files lde.RockFiles
---@param dir string
---@param packageName string
function modules.detect(files, dir, packageName)
	if next(files.scripts) == nil then addPrograms(files, dir) end
	local prefix = ""
	for _, name in ipairs({ "src", "lua", "lib" }) do
		if fs.isdir(path.join(dir, name)) then
			prefix = name .. "/"
			break
		end
	end
	for file in fs.scan(path.join(dir, prefix), "**") do
		file = file:gsub("\\", "/")
		const extension = path.extension(file)
		if file:find("^bin/") or NOT_SOURCES[file:match("^[^/]+") or ""] or extension ~= "lua" and extension ~= "c" then continue end
		local name = file:gsub("%.%w+$", ""):gsub("/", "."):gsub("%.?init$", "")
		if name == "" then name = packageName end
		const isInit = file:match("%f[%w]init%.%w+$") ~= nil
		if extension == "lua" then
			-- x.lua wins over x/init.lua, as with `require`. That one is still there as x.init.
			if isInit and fs.exists(path.join(dir, prefix, (file:gsub("/?init%.lua$", ".lua")))) then name ..= ".init" end
			files.modules[name] = prefix .. file
		elseif extension == "c" and not (isInit and files.nativeModules[name]) then
			files.nativeModules[name] = { sources = { prefix .. file }, libraries = {}, libdirs = {}, incdirs = {}, defines = {} }
		end
	end
end

return modules

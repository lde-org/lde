--- A directory with rocks, as LuaRocks has it. Behind each of them is a project of lde, and what is in the tree is only
--- a copy of what lde has installed for that.
const fs = require("fs")
const json = require("json")
const path = require("path")

const md5 = require("util.md5")

const HOME, ROCKS = ".lde-project", path.join("lib", "luarocks", "rocks-5.1")
const LUA, LIBRARIES = path.join("share", "lua", "5.1"), path.join("lib", "lua", "5.1")
const LIBRARY_EXTENSIONS = { so = true, dylib = true, dll = true } ---@type table<string, true>

---@class suite.Dependency
---@field luarocks string?
---@field version string?
---@field path string?
---@field rockspec string?

---@class suite.Rock
---@field name string
---@field version string
---@field rockspec string # Its text.

---@class suite.Tree
---@field dir string
---@field project string
---@field dependencies table<string, suite.Dependency>
const Tree = {}
Tree.__index = Tree

---@param dir string
---@return suite.Tree
function Tree.open(dir)
	const project = path.join(dir, HOME)
	const known = json.decode(fs.read(path.join(project, "lde.json")) or "{}"):unpack() --[[@as { dependencies: table<string, suite.Dependency>? }]]
	return setmetatable({ dir = dir, project = project, dependencies = known.dependencies or {} }, Tree)
end

function Tree:save()
	fs.mkdirAll(path.join(self.project, "src"))
	fs.write(path.join(self.project, "src", "init.lua"), "")
	assert(fs.write(path.join(self.project, "lde.json"),
		json.encode({ name = "suite-tree", version = "0.1.0", dependencies = self.dependencies })))
end

---@param name string
---@return string? # The version.
function Tree:find(name)
	const entries = fs.readdir(path.join(self.dir, ROCKS, name:lower()))
	const entry = entries and entries()
	return entry and entry.name or nil
end

---@param text string
---@return table<string, unknown>
local function evaluate(text)
	const values = {} ---@type table<string, unknown>
	setfenv(assert(loadstring(text)), values)()
	return values
end
Tree.evaluate = evaluate

---@param value unknown
---@param indent string
---@return string
local function write(value, indent)
	if type(value) ~= "table" then return ("%q"):format(tostring(value)) end
	const keys, lines = {}, {} ---@type string[], string[]
	for key in pairs(value) do keys[#keys + 1] = tostring(key) end
	table.sort(keys)
	for index, key in ipairs(keys) do
		const name = key:find("^[%a_][%w_]*$") and key or ("[%q]"):format(key)
		lines[index] = indent .. "   " .. name .. " = " .. write((value --[[@as table<string, unknown>]])[key], indent .. "   ")
	end
	return "{\n" .. table.concat(lines, ",\n") .. "\n" .. indent .. "}"
end

---@param into table<string, unknown>
---@param file string
---@param content string
local function addToManifest(into, file, content)
	local at = into
	for part in path.dirname(file):gmatch("[^/\\]+") do
		if part ~= "." then
			at[part] = at[part] or {}
			at = at[part] --[[@as table<string, unknown>]]
		end
	end
	at[path.basename(file)] = md5.sumhexa(content)
end

---@param rock suite.Rock
---@param place string # Of the rock in the project.
function Tree:copyRock(rock, place)
	const dir = path.join(self.dir, ROCKS, rock.name, rock.version)
	const manifest = {} ---@type table<string, table<string, unknown>>
	---@param kind "lua"|"lib"|"bin"
	---@param from string
	---@param target string
	---@param file string
	local function copy(kind, from, target, file)
		const content = assert(fs.read(from), from)
		const to = path.join(self.dir, target, file)
		fs.mkdirAll(path.dirname(to))
		assert(fs.copy(from, to))
		manifest[kind] = manifest[kind] or {}
		addToManifest(assert(manifest[kind]), file, content)
	end

	const modulesDir = path.dirname(place)
	const isModule = {} ---@type table<string, true>
	for file in (fs.read(path.join(place, ".lde-files")) or ""):gmatch("[^\r\n]+") do
		const from = path.join(modulesDir, file)
		isModule[path.normalize(from)] = true
		if fs.isdir(from) then
			-- With documentation, for example.
			fs.mkdirAll(dir)
			assert(fs.copy(from, path.join(dir, file)))
			continue
		end
		const isLibrary = LIBRARY_EXTENSIONS[path.extension(file) or ""]
		copy(isLibrary and "lib" or "lua", from, isLibrary and LIBRARIES or LUA, file)
	end
	-- What else is in the directory of a rock are its programs.
	for entry in fs.readdir(place) or || -> nil do
		const file = path.join(place, entry.name)
		if entry.type == "file" and entry.name:sub(1, 1) ~= "." and not isModule[path.normalize(file)] then
			copy("bin", file, "bin", entry.name)
			const own = path.join(dir, "bin", entry.name)
			fs.mkdirAll(path.dirname(own))
			assert(fs.copy(file, own))
		end
	end

	fs.mkdirAll(dir)
	const spec = rock.name .. "-" .. rock.version .. ".rockspec"
	addToManifest(manifest --[[@as table<string, unknown>]], spec, rock.rockspec)
	assert(fs.write(path.join(dir, spec), rock.rockspec))
	assert(fs.write(path.join(dir, "rock_manifest"), "rock_manifest = " .. write(manifest, "") .. "\n"))
end

--- Makes the tree what the project is now.
---@param find fun(name: string, place: string): suite.Rock?
function Tree:copyAll(find)
	for _, name in ipairs({ "share", "lib", "bin" }) do fs.rmdir(path.join(self.dir, name)) end
	fs.mkdirAll(path.join(self.dir, ROCKS))
	const target = path.join(self.project, "target")
	for entry in fs.readdir(target) or || -> nil do
		const place = path.join(target, entry.name)
		const rock = fs.exists(path.join(place, ".lde-files")) and find(entry.name, place)
		if rock then self:copyRock(rock, place) end
	end
end

return Tree

--- Two libraries can have functions with the same name, which is no problem as long as each is a file of its own. A
--- program can only have one of them.
const fs = require("fs")
const path = require("path")
const util = require("util")

const builder = require("lde-core.native.builder")
const libraryExports = require("lde-core.native.library-exports")

const HEADERS = { "lua.h", "lauxlib.h", "lualib.h", "luajit.h" }

---@class lde.staticlib.Conflicts
---@field private owners table<string, string> # The library, by the name of what it defines.
---@field private isTaken table<string, true> # What is in the object files. Several modules of a rock have the same ones.
---@field private headers string? # Of LuaJIT, which is in each program.
const Conflicts = {}
Conflicts.__index = Conflicts

--- Some, like luaossl, load themselves once more to stay in memory. A program cannot be loaded like that.
--- What asks for `lde_sym`, the one function a program of lde exports, is made to be in one.
---@param content string # Of an object file.
---@return boolean
local function asksForItsFile(content)
	if content:find("lde_sym\0", 1, true) then return false end
	-- An object file is full of zeros, so the search does not begin with one.
	local at = content:find("dladdr\0", 1, true)
	while at do
		if content:sub(at - 1, at - 1) == "\0" or content:sub(at - 2, at - 1) == "\0_" then return true end
		at = content:find("dladdr\0", at + 1, true)
	end
	return false
end

---@return lde.staticlib.Conflicts
function Conflicts.new() return setmetatable({ owners = {}, isTaken = {} }, Conflicts) end

--- Some modules bring functions of a newer Lua, which LuaJIT has as well.
---@private
---@param name string
---@return boolean
function Conflicts:isOfLua(name)
	if not name:find("^lua") then return false end
	if not self.headers then
		const dir = path.join(builder.getLuajitDir(require("lde-core.base.target").get()), "include")
		const texts = {} ---@type string[]
		for _, header in ipairs(HEADERS) do texts[#texts + 1] = fs.read(path.join(dir, header)) or "" end
		self.headers = table.concat(texts, "\n")
	end
	return self.headers:find("%f[%w_]" .. name .. "%f[^%w_]") ~= nil
end

--- Takes the object files of a library in, unless there is something in them that is there already.
---@param library string
---@param objects string[]
---@return string[]? needed # Without those that are there already.
---@return string? conflict
function Conflicts:add(library, objects)
	const defined, needed, keys = {}, {}, {} ---@type table<string, true>, string[], string[]
	for _, object in ipairs(objects) do
		const content = fs.read(object) or ""
		const key = #content .. ":" .. util.hash(content)
		if self.isTaken[key] then continue end
		needed[#needed + 1] = object
		keys[#keys + 1] = key
		if asksForItsFile(content) then return nil, "it asks for the file it is in" end
		-- One in a format that nobody can read may still be fine for the linker.
		for name in pairs(libraryExports.definitions(object) or {}) do
			const owner = self.owners[name] or self:isOfLua(name) and "LuaJIT"
			if owner then return nil, ("it defines %s, and so does %s"):format(name, owner) end
			defined[name] = true
		end
	end
	for name in pairs(defined) do self.owners[name] = "'" .. library .. "'" end
	for _, key in ipairs(keys) do self.isTaken[key] = true end
	return needed
end

return Conflicts

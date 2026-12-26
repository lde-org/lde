--- Which files a build script may use. Whatever path it gives, what counts is where that really leads.
const fs = require("fs")
const path = require("path")

---@class lde.build.Places
---@field private base string # What relative paths start from.
---@field private writable string[] # Without any links on the way.
---@field private readable string[]
const Places = {}
Places.__index = Places

---@param dirs string[]
---@return string[]
local function getReal(dirs)
	const real = {} ---@type string[]
	for _, dir in ipairs(dirs) do real[#real + 1] = fs.realpath(dir) end
	return real
end

---@param writable string[] # The first one is what relative paths start from.
---@param readable string[]
---@return lde.build.Places
function Places.new(writable, readable)
	return setmetatable({ base = assert(writable[1]), writable = getReal(writable), readable = getReal(readable) }, Places)
end

---@param file string
---@param dirs string[]
---@return boolean
local function isInside(file, dirs)
	for _, dir in ipairs(dirs) do
		if file == dir or file:sub(1, #dir + 1) == dir .. path.separator then return true end
	end
	return false
end

--- Where a path leads, for one that may not exist yet as well: then it is up to the directories which do.
---@param file string
---@return string
local function follow(file)
	local rest = ""
	local place = file
	while true do
		const real = fs.realpath(place)
		if real then return rest == "" and real or real .. rest end
		-- A link to something that does not exist yet would be made there.
		const parent = path.dirname(place)
		if fs.islink(place) or parent == place then return "" end
		rest = path.separator .. path.basename(place) .. rest
		place = parent
	end
end

---@param given string
---@param isAllowed fun(real: string): boolean
---@param what string
---@param isOfDirectory boolean # The entry itself is meant, and not what it leads to.
---@return string file
function Places:find(given, isAllowed, what, isOfDirectory)
	if type(given) ~= "string" or given:find("%z") then error("a path has to be a string", 0) end
	const file = path.normalize(path.isAbsolute(given) and given or path.join(self.base, given))
	const real = isOfDirectory and path.join(follow(path.dirname(file)), path.basename(file)) or follow(file)
	if isAllowed(real) then return file end
	error("a build.lua cannot " .. what .. " " .. given .. ": it is outside of its own directories", 0)
end

---@param given string
---@return string file
function Places:toRead(given)
	const writable, readable = self.writable, self.readable
	return self:find(given, real -> isInside(real, writable) or isInside(real, readable), "read", false)
end

---@param given string
---@return string file
function Places:toWrite(given)
	const writable = self.writable
	return self:find(given, real -> isInside(real, writable), "write to", false)
end

--- To delete or to rename it. That is about the directory it is in.
---@param given string
---@return string file
function Places:toRemove(given)
	const writable = self.writable
	return self:find(given, function(real)
		for _, dir in ipairs(writable) do
			if real == dir then return false end
		end
		return isInside(real, writable)
	end, "remove", true)
end

return Places

--- Notes what a build uses, so that it is made again when something of that changes. Nobody has to say it: a script can
--- only get at files through the functions of `build`.
const fs = require("fs")
const path = require("path")

--- "file" is one, which may not exist. "list" is which files are in a directory, and "tree" also what is in them.
---@alias lde.build.UsageKind "file" | "list" | "tree"

---@class lde.build.Usage
---@field private roots string[] # What a command could read and may change, without links on the way.
---@field private own string[] # What the build makes itself.
---@field private lines table<string, true>
const Usage = {}
Usage.__index = Usage

---@param dir string
---@param file string
---@return boolean
local function contains(dir, file) return file == dir or file:sub(1, #dir + 1) == dir .. path.separator end

---@param roots string[]
---@param own string[]
---@return lde.build.Usage
function Usage.new(roots, own) return setmetatable({ roots = roots, own = own, lines = {} }, Usage) end

---@private
---@param kind lde.build.UsageKind
---@param place string
function Usage:add(kind, place)
	for _, dir in ipairs(self.own) do
		if contains(dir, place) then return end
	end
	-- A line for each. Nobody has such names, and all of it is safe.
	if place:find("\n", 1, true) then return self:everything() end
	self.lines[kind .. " " .. place] = true
end

---@param file string # Absolute.
function Usage:file(file) self:add("file", path.normalize(file)) end

---@param dir string # Absolute.
function Usage:list(dir) self:add("list", path.normalize(dir)) end

--- A directory is only noted if it belongs to the package or its dependencies: that of the system has thousands of files.
---@param dir string # Absolute.
function Usage:tree(dir)
	const place = fs.realpath(dir) or path.normalize(dir)
	for _, root in ipairs(self.roots) do
		if contains(root, place) then return self:add("tree", place) end
	end
end

--- For a command: nobody knows what it reads, but the sandbox says what it could.
function Usage:everything()
	for _, root in ipairs(self.roots) do self.lines["tree " .. root] = true end
end

---@param file string
function Usage:write(file)
	const lines = {} ---@type string[]
	for line in pairs(self.lines) do lines[#lines + 1] = line .. "\n" end
	table.sort(lines)
	fs.write(file, table.concat(lines))
end

return Usage

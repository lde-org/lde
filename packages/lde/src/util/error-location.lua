--- Finds the place in the source which an error of Lua or Teal is about.
const fs = require("fs")
const path = require("path")

---@class lde.ErrorLocation
---@field file string
---@field line integer
---@field column integer? # Only compilers know it.
---@field message string
---@field lines string[]? # Of the file, if it was found.

---@class lde.ErrorSource
---@field dir string # Where relative paths start.
---@field file string? # What ran, for when the file in the error is not found.
---@field pkg lde.Package? # What ran, if it is a package: errors name its files in target/, users know them in src/.

--- Whether a message starts with a position. A path may have spaces, if it is one.
---@param text string
local function startsWithPosition(text)
	return text:find("^%S+:%d+: ") ~= nil or text:find("^%S*[/\\].-:%d+: ") ~= nil
end

--- Takes off what loaders put in front of the real position. `coroutine.wrap` and those who raise an error once more add
--- where they are as well.
---@param text string
---@return string
local function stripLoaders(text)
	while true do
		const rest = text:match('^%[string "[^"]*"%]:%d+: (.+)$') or text:match("^[^\n]-%.%w+:%d+: (.+)$")
		if not rest or not startsWithPosition(rest) then break end
		text = rest
	end
	return (text:gsub("^error loading module .-\n%s*", "", 1))
end

---@param text string
---@return lde.ErrorLocation?
local function parse(text)
	const compiled = text:match("^Failed to compile .-:\n(.*)$")
	if compiled then
		const file, line, column, message = compiled:match("^(.-):(%d+):(%d+): (.*)$")
		if file then
			return { file = path.normalize(file), line = assert(tonumber(line)), column = tonumber(column), message = message }
		end
		text = compiled
	end

	text = stripLoaders(text)
	-- The position is in the first line. The others may have some of their own: what a program printed, say.
	const first, rest = text:match("^([^\n]*)(.*)$")
	-- The message may name one as well, so a name with an extension ends where that does.
	local file, line, message = (first or ""):match("^([^\n]-%.%w+):(%d+): (.*)$")
	if not file then file, line, message = (first or ""):match("^(.*):(%d+): (.*)$") end
	if file then message ..= rest else file, line, message = text:match("^(.*):(%d+): (.*)$") end
	if not file then return nil end

	-- A chunk with a path for a name is a file. One of `-e` keeps its brackets.
	const inner = file:match('.*%[string "(.-)"%]$') or file:match(".*%[(.-)%]$")
	if inner and inner:find("[/\\]") then file = inner end
	return { file = file, line = assert(tonumber(line)), message = message }
end

--- LuaJIT cuts long names to "..." and their end, which may start in the middle of a directory.
---@param name string
---@param source lde.ErrorSource
---@return string?
local function findShortened(name, source)
	const places = { source.dir } ---@type string[]
	if source.pkg then places[2], places[3] = source.pkg:getModulesDir(), source.pkg:getTargetDir() end
	local tail = name:match("^%.%.%.[/\\]*(.*)$")
	while tail and tail ~= "" do
		for _, dir in ipairs(places) do
			const file = path.join(dir, tail)
			if fs.isfile(file) then return file end
		end
		tail = tail:match("^[^/\\]*[/\\](.*)$")
	end
	return nil
end

---@param name string
---@param source lde.ErrorSource
---@return string?
local function findFile(name, source)
	name = name:gsub("^@", "")
	if name:sub(1, 3) == "..." then return findShortened(name, source) or source.file end
	if fs.isfile(name) then return name end
	const relative = path.join(source.dir, name)
	return fs.isfile(relative) and relative or source.file
end

--- The file which was copied or compiled to this one.
---@param file string
---@param source lde.ErrorSource
---@return string
local function originalOf(file, source)
	const copies = { [path.join(source.dir, "target", "tests")] = path.join(source.dir, "tests") }
	if source.pkg then copies[source.pkg:getTargetDir()] = source.pkg:getSrcDir() end
	for copy, original in pairs(copies) do
		if file:sub(1, #copy + 1) == copy .. path.separator then
			const mapped = path.join(original, file:sub(#copy + 2))
			if fs.exists(mapped) then return mapped end
		end
	end
	return file
end

---@param text string
---@return string[]
local function splitLines(text)
	const lines = {} ---@type string[]
	for line in (text:gsub("\n$", "") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
	return lines
end

---@param err string
---@param source lde.ErrorSource
---@return lde.ErrorLocation? # Nothing if the error has no position.
local function locate(err, source)
	const location = parse(err)
	if not location then return nil end
	const file = findFile(location.file, source)
	const content = file and fs.read(file)
	if not file or not content then return location end

	location.file = originalOf(file, source)
	const lines = splitLines(location.file == file and content or fs.read(location.file) or content)
	-- An error at '<eof>' is one line after the last.
	if location.line == #lines + 1 then location.line = #lines end
	if location.line <= #lines then location.lines = lines end
	return location
end

return locate

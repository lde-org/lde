--- Finds out what CMake linked into a shared library: its object files are still there, so that nothing has to be
--- compiled again to link them into an executable.
const fs = require("fs")
const path = require("path")

--- What of a command line the executable needs, too. The rest is about the shared library itself: -shared, -soname.
const NEEDED_OPTIONS = { "^%-l", "^%-L", "^%-pthread$", "^%-static$", "^%-Wl,%-framework,", "^%-Wl,%-weak_framework," }
const LIBRARY_FILES = { "%.a$", "%.lib$", "%.dylib$", "%.so%.?%d*$" }
const OBJECT_FILES = { "%.o$", "%.obj$" }
const ALL_OBJECTS = "[/\\]objects%.a$" -- Made on the way for MinGW, of the objects which are named as well.

---@param text string
---@param patterns string[]
---@return boolean
local function matchesAny(text, patterns)
	for _, pattern in ipairs(patterns) do
		if text:find(pattern) then return true end
	end
	return false
end

--- The arguments of a command line, without the output. `-framework X` becomes one argument, as the order of single
--- ones may change.
---@param line string
---@return string[]
local function splitArguments(line)
	const quoted = line:gsub('"([^"]*)"', |text| -> (text:gsub("%s", "\1")))
	const arguments = {} ---@type string[]
	local option ---@type string?
	for word in quoted:gmatch("%S+") do
		const token = word:gsub("\1", " ")
		if token == "-framework" or token == "-weak_framework" or token == "-o" then
			option = token
		else
			-- $<...> is an expression that CMake did not evaluate.
			if option ~= "-o" and not token:find("$<", 1, true) then
				arguments[#arguments + 1] = option and "-Wl," .. option .. "," .. token or token
			end
			option = nil
		end
	end
	return arguments
end

--- Adds what to link of a command line.
---@param info lde.staticlib.Info
---@param buildDir string
---@param line string
local function addArguments(info, buildDir, line)
	for _, token in ipairs(splitArguments(line)) do
		const file = path.isAbsolute(token) and token or path.join(buildDir, token)
		if token:sub(1, 1) == "-" then
			if matchesAny(token, NEEDED_OPTIONS) then info.libs[#info.libs + 1] = token end
		elseif matchesAny(token, OBJECT_FILES) then
			if fs.exists(file) then info.objects[#info.objects + 1] = file end
		elseif matchesAny(token, LIBRARY_FILES) and not token:find(ALL_OBJECTS) then
			-- One that is not there is of the system, as kernel32.lib.
			info.libs[#info.libs + 1] = fs.exists(file) and file or token
		end
	end
end

--- Whether CMake may call a library `name` if it was installed as `library`.
---@param library string
---@param name string
---@return boolean
local function isSameLibrary(library, name)
	if name == library or name:sub(1, #library + 1) == library .. "." then return true end
	const stem = library:gsub("%.%w+$", "")
	-- libcurl.dylib is only a link to libcurl.4.8.0.dylib.
	if library:find("%.dylib$") then
		return name:sub(1, #stem + 1) == stem .. "." and name:find("^[%d.]+%.dylib$", #stem + 2) ~= nil
	end
	-- MinGW writes libfoo.dll for what others call foo.dll.
	return library:find("%.dll$") ~= nil and name:gsub("%.dll$", ""):gsub("^lib", "") == stem:gsub("^lib", "")
end

--- Reads the rules of Ninja: `build <outputs>: <rule> <inputs>`, and below it variables. Several rules may have the
--- name of the library, as links to it have one, too. That with object files is the right one.
---@param buildDir string
---@param library string
---@return lde.staticlib.Info?
local function readNinja(buildDir, library)
	const content = fs.read(path.join(buildDir, "build.ninja")) or ""
	local found, current ---@type lde.staticlib.Info?, lde.staticlib.Info?
	for line in content:gmatch("[^\r\n]+") do
		-- Most lines are something else, and there are many.
		local output, inputs = nil, "" ---@type string?, string?
		if line:sub(1, 6) == "build " then output, inputs = line:match("^build ([^ :]+).-:%s*%S+%s+(.*)$") end
		if output and isSameLibrary(library, path.basename(output)) then
			current = { objects = {}, libs = {} }
			for token in (inputs or ""):gmatch("%S+") do
				if matchesAny(token, OBJECT_FILES) then addArguments(current, buildDir, token) end
			end
			if #current.objects > 0 then found = current end
		elseif line:find("^%S") then
			current = nil
		elseif current then
			addArguments(current, buildDir, line:match("^%s*LINK_LIBRARIES%s*=%s*(.*)$") or "")
		end
	end
	return found
end

--- The arguments which a command has in files of their own, as `@name`, because it would get too long.
---@param command string
---@param dir string
---@return string
local function insertFiles(command, dir)
	return (command:gsub("@(%S+)", |name| -> fs.read(path.join(dir, (name:gsub("\\", "/")))) or ""))
end

--- For make, CMake writes the commands that link a target to a file. The paths in there start at the directory that
--- `CMakeFiles` is in.
---@param buildDir string
---@param library string
---@return lde.staticlib.Info?
local function readLinkCommands(buildDir, library)
	for file in fs.scan(buildDir, "**/link.txt") do
		const place = path.join(buildDir, file)
		const command = fs.read(place) or ""
		const output = command:match("%s%-o%s+(%S+)")
		if output and isSameLibrary(library, output:match("[^/\\]+$") or "") then
			const dir = path.dirname(path.dirname(path.dirname(place)))
			const info = { objects = {}, libs = {} } ---@type lde.staticlib.Info
			addArguments(info, dir, insertFiles(command, dir))
			if #info.objects > 0 then return info end
		end
	end
	return nil
end

--- Where CMake was run: in the directory itself, or up to two levels below it, as in curl/build.
---@param dir string
---@param depth integer
---@param found string[]
---@return string[]
local function findBuildDirs(dir, depth, found)
	if fs.exists(path.join(dir, "CMakeCache.txt")) then found[#found + 1] = dir end
	const entries = depth > 0 and fs.readdir(dir)
	if entries then
		for entry in entries do
			if entry.type == "dir" then findBuildDirs(path.join(dir, entry.name), depth - 1, found) end
		end
	end
	return found
end

---@param dir string # Of a package that was built.
---@param library string # Its name in `dir`.
---@return lde.staticlib.Info?
local function readCMake(dir, library)
	for _, buildDir in ipairs(findBuildDirs(dir, 2, {})) do
		const info = readNinja(buildDir, library) or readLinkCommands(buildDir, library)
		if info then return info end
	end
	return nil
end

return readCMake

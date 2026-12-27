--- Remembers what a build system linked into a library, so that `lde compile` can link the same into a program. The
--- compiler of lde, which make and the others get, writes down how it was called: see `native/shims.lua`.
const fs = require("fs")
const path = require("path")

const bounds = require("lde-core.build.rock.bounds")
const execute = require("lde-core.build.rock.execute")
const library = require("lde-build.library")
const getStaticLibraries = require("lde-core.native.static-libraries")
const metadata = require("lde-core.native.static-library.metadata")
const readCMake = require("lde-core.native.static-library.cmake")

const links = {}

const LIBRARY_EXTENSIONS = { so = true, dylib = true } ---@type table<string, true>
const SOURCES = { "%.c$", "%.cc$", "%.cpp$", "%.cxx$" }
--- They are about the shared library, and not about what is in it.
const OF_THE_LINK = { "^%-shared", "^%-bundle$", "^%-dynamiclib$", "^%-l", "^%-L", "^%-Wl,", "^%-static" }

---@class lde.build.Link
---@field compiler string
---@field dir string # Where it was called.
---@field output string # Absolute.
---@field objects string[]
---@field sources string[]
---@field flags string[] # To compile the sources with.
---@field libraries string[]
---@field isComplete boolean # Whether all that it was called with is known here.

---@param text string
---@param patterns string[]
---@return boolean
local function matchesAny(text, patterns)
	for _, pattern in ipairs(patterns) do
		if text:find(pattern) then return true end
	end
	return false
end

---@param context lde.build.RockContext
---@return string
local function getDir(context) return path.join(context.outputDir, ".lde-tmp", "links") end

---@param text string
---@return lde.build.Link
local function parse(text)
	const lines = {} ---@type string[]
	for line in text:gmatch("([^\n]*)\n") do lines[#lines + 1] = line end
	const link = {
		compiler = assert(lines[1]), dir = lines[2] or "", output = "", objects = {}, sources = {}, flags = {}, libraries = {}, isComplete = true,
	} ---@type lde.build.Link
	local index = 3
	---@return string
	local function takeNext()
		index += 1
		return lines[index] or ""
	end
	while index <= #lines do
		const word = assert(lines[index])
		const file = path.isAbsolute(word) and word or path.join(link.dir, word)
		if word == "-o" then
			const output = takeNext()
			link.output = path.isAbsolute(output) and output or path.join(link.dir, output)
		elseif word == "-undefined" or word == "-soname" or word == "-install_name" or word == "-Xlinker" then
			takeNext()
		elseif word == "-framework" then
			link.libraries[#link.libraries + 1] = "-Wl,-framework," .. takeNext()
		elseif word:sub(1, 1) == "@" then
			link.isComplete = false
		elseif matchesAny(word, SOURCES) then
			link.sources[#link.sources + 1] = file
		elseif word:find("^[^-].*%.l?o$") then
			link.objects[#link.objects + 1] = file
		elseif word:find("^[^-].*%.a$") or word:find("^[^-].*%.so[%d.]*$") or word:find("^[^-].*%.dylib$") then
			link.libraries[#link.libraries + 1] = file
		elseif word:find("%.rlib$") then
			link.isComplete = false
		elseif word:find("^%-l") or word == "-pthread" then
			link.libraries[#link.libraries + 1] = word
		elseif word:find("^%-L.") then
			const place = word:sub(3)
			link.libraries[#link.libraries + 1] = "-L" .. (path.isAbsolute(place) and place or path.join(link.dir, place))
		elseif word ~= "" and not matchesAny(word, OF_THE_LINK) then
			link.flags[#link.flags + 1] = word
		end
		index += 1
	end
	-- Only this one adds it by itself.
	if path.basename(link.compiler):find("++", 1, true) then link.libraries[#link.libraries + 1] = jit.os == "OSX" and "-lc++" or "-lstdc++" end
	return link
end

--- What the compiler needs in its environment to write down what it links.
---@param context lde.build.RockContext
---@return string dir
function links.prepare(context)
	const dir = getDir(context)
	fs.mkdirAll(dir)
	return dir
end

---@param context lde.build.RockContext
---@return lde.build.Link[] # The last one first: one may be linked again before it is installed.
local function read(context)
	const dir, found = getDir(context), {} ---@type string, { link: lde.build.Link, time: number, name: string }[]
	for entry in fs.isdir(dir) and fs.readdir(dir) or || -> nil do
		const file = path.join(dir, entry.name)
		found[#found + 1] = { link = parse(assert(fs.read(file))), time = tonumber(fs.stat(file)?.modifyTime) or 0, name = entry.name }
	end
	table.sort(found, |one, other| -> one.time == other.time and one.name > other.name or one.time > other.time)
	const sorted = {} ---@type lde.build.Link[]
	for index, entry in ipairs(found) do sorted[index] = entry.link end
	return sorted
end

---@param all lde.build.Link[]
---@param file string # What was installed.
---@return lde.build.Link?
local function find(all, file)
	const content, name = fs.read(file), path.basename(file)
	local candidate ---@type lde.build.Link?
	for _, link in ipairs(all) do
		if content == fs.read(link.output) then return link end
		-- It may have been stripped on the way.
		if not candidate and path.basename(link.output) == name then candidate = link end
	end
	return candidate
end

--- What was compiled and linked in one step has left no object files.
---@param context lde.build.RockContext
---@param link lde.build.Link
---@return boolean
local function compile(context, link)
	const dir = path.join(context.outputDir, ".lde-tmp")
	for index, source in ipairs(link.sources) do
		const object = path.join(dir, "linked-" .. index .. "-" .. path.basename(source) .. ".o")
		const args = {} ---@type string[]
		for place, flag in ipairs(link.flags) do args[place] = flag end
		for _, word in ipairs({ "-c", source, "-o", object }) do args[#args + 1] = word end
		if execute(context, link.compiler, args, {}, { dir = link.dir, what = "run the C compiler" }) then return false end
		link.objects[#link.objects + 1] = object
	end
	return true
end

--- The build wrote the list itself, and could name any file of the user in it. lde copies only what is of this build.
---@param context lde.build.RockContext
---@param files string[]
---@return boolean
local function areOwn(context, files)
	for _, file in ipairs(files) do
		if not fs.isfile(file) or not bounds.isInside(context.outputDir, file) then return false end
	end
	return #files > 0
end

--- Archives of the rock itself, which are gone after the build. Those of the system stay where they are.
---@param context lde.build.RockContext
---@param libraries string[]
---@param output string
---@return string[]?
local function keepLibraries(context, libraries, output)
	const kept, own = {}, context.dir .. path.separator ---@type string[], string
	for index, word in ipairs(libraries) do
		const isOwn = word:sub(1, #own) == own
		-- To find it there again, it would have to be searched like the linker does.
		if word:sub(1, #own + 2) == "-L" .. own or isOwn and not (word:find("%.a$") and areOwn(context, { word })) then return nil end
		kept[index] = isOwn and library.keep({ word }, output, "lib")[1] or word
	end
	return kept
end

---@param context lde.build.RockContext
---@param file string # What was installed.
---@param objects string[]
---@param libraries string[]
local function write(context, file, objects, libraries)
	const kept = areOwn(context, objects) and keepLibraries(context, libraries, file)
	-- Without, the library is taken along as a file, which works as well.
	if kept then metadata.write(path.dirname(file), path.basename(file), { objects = library.keep(objects, file, "obj"), libs = kept }) end
end

--- There is no compiler for Windows which writes a list. CMake has one itself.
---@param context lde.build.RockContext
---@param file string
local function keepOfCMake(context, file)
	const known = readCMake(context.dir, path.basename(file))
	if not known then return end
	const libraries = known.libs
	for _, object in ipairs(known.objects) do
		if object:find("%.c[pcx][px]?%.obj$") then
			libraries[#libraries + 1] = "-L" .. (getStaticLibraries() or ".")
			libraries[#libraries + 1] = "-lc++"
			break
		end
	end
	write(context, file, known.objects, libraries)
end

--- Called when everything is installed, and the build directory is still there.
---@param context lde.build.RockContext
function links.keep(context)
	const all = read(context)
	for _, place in ipairs(context.installed) do
		const file, extension = path.join(context.modulesDir, place), path.extension(place) or ""
		const link = LIBRARY_EXTENSIONS[extension] and find(all, file)
		if link and link.isComplete and compile(context, link) then write(context, file, link.objects, link.libraries) end
		if extension == "dll" then keepOfCMake(context, file) end
	end
end

return links

--- Object files which were compiled before, for the next build of a package: that of a newer version, for example.
---
--- An object is the same if all of this is:
---
--- - the source, and every header the compiler has read
--- - where each header could have been found: one which is new may hide another one, or be asked for with `__has_include`
--- - what the compiler does with its flags on this machine, which it says itself: settings of the system count as well
---
--- What cannot be told like this is compiled each time: see `UNKNOWN` and `inspect`. Only clang is asked, as it is the
--- one which does everything itself, and says which version it is.
const fs = require("fs")
const path = require("path")
const util = require("util")

const system = require("util.system")

--- To be increased when the same key leads to other objects than before.
const VERSION = "1"

const LANGUAGES = { c = "c", cc = "c++", cpp = "c++", cxx = "c++" } ---@type table<string, string>

--- Where the flags put a directory which is searched, or a file which is included.
const SEARCHED = { ["-I"] = true, ["-iquote"] = true, ["-isystem"] = true, ["-idirafter"] = true } ---@type table<string, true>
const INTERNAL = { ["-internal-isystem"] = true, ["-internal-externc-isystem"] = true } ---@type table<string, true>

--- With these an object is made of more than sources, or there are more files than the object.
const UNKNOWN = {
	"^@", "^%-f?plugin", "^%-fpass%-plugin", "^%-Xclang$", "^%-Xpreprocessor$", "^%-Wp,", "^%-save%-temps", "^%-%-?coverage", "^%-fprofile",
	"^%-ftest%-coverage", "^%-gsplit", "^%-fmodule", "^%-include", "^%-imacros", "^%-iprefix", "^%-iwithprefix", "^%-iframework", "^%-F",
	"^%-ivfsoverlay", "^%-M", "^%-E$", "^%-S$", "^%-x", "^%-fsanitize", "^%-flto", "^%-ftime%-trace", "^%-emit", "^%-fxray",
	"^%-fbasic%-block", "^%-I%-$", "^%-working%-directory", "^%-embed",
}

--- What a file has in it which the compiler looks up. nil if it cannot be told.
---@class lde.build.SourceText
---@field digest string
---@field names string[] # Of the files it includes, or asks for.

--- What a source is compiled with.
---@class lde.build.Compilation
---@field private dir string # In the store, for this source with these flags.
---@field private cwd string
---@field private source string # Absolute.
---@field private searched string[]

---@class lde.build.ObjectStore
---@field private dir string
---@field private compiler string # Which one it is.
---@field private own string[] # Directories which only the build itself writes to.
---@field private settings table<string, { text: string, searched: string[] } | false> # By flags. false if these cannot be used.
---@field private texts table<string, lde.build.SourceText | false> # By file.
---@field private exists table<string, boolean> # By file.
const ObjectStore = {}
ObjectStore.__index = ObjectStore

---@param dir string # Only for what comes from the same place: others could put anything in there.
---@param compiler string
---@param own string[]
---@return lde.build.ObjectStore
function ObjectStore.new(dir, compiler, own)
	const places = {} ---@type string[]
	for index, place in ipairs(own) do places[index] = fs.realpath(place) or place end
	return setmetatable({ dir = dir, compiler = compiler, own = places, settings = {}, texts = {}, exists = {} }, ObjectStore)
end

--- Files may have changed since the last call of the compiler.
function ObjectStore:forgetFiles() self.texts, self.exists = {}, {} end

--- 128 bits, as nobody looks at the content again.
---@param text string
---@return string
local function digest(text) return util.hash(text) .. util.hash(text, 1) end

--- The time, files which the assembler or the compiler puts in as they are, and another way to write `#`.
const UNTOLD = { "__DATE__", "__TIME__", "__TIMESTAMP__", ".incbin", "__has_embed", "%:" }

--- Every `#` of a source, and what may begin a directive there: a comment may have some as well.
---@param text string
---@param add fun(name: string)
---@return boolean isKnown # False if a name comes from a macro, or is written in a way that nobody uses.
local function readDirectives(text, add)
	local at = text:find("#", 1, true)
	while at do
		const word, after = text:match("^[ \t]*([%a_/\\]?[%a_]*)[ \t]*()", at + 1)
		if word:sub(1, 7) == "include" or word == "import" then
			const name = text:match('^["<]([^">\n]+)[">]', after)
			const before = text:sub(math.max(1, at - 200), at - 1)
			if name then
				add(name)
			elseif text:find("^[%a_/\\]", after) and (before:find("^[ \t]*$") or before:find("[\n/][ \t]*$")) then
				return false
			end
		elseif word == "embed" or word:find("^[/\\]") then
			return false
		end
		at = text:find("#", after, true)
	end
	return true
end

---@param text string
---@param add fun(name: string)
---@return boolean isKnown
local function readQuestions(text, add)
	local at = text:find("__has_include", 1, true)
	while at do
		const open, after = text:match("^__has_include[_next]*%s*(%(?)%s*()", at)
		const name = open == "(" and text:match('^["<]([^">\n]+)[">]', after)
		if name then add(name) elseif open == "(" and text:find("^[%a_/\\]", after) then return false end
		at = text:find("__has_include", after, true)
	end
	return true
end

---@param text string
---@return lde.build.SourceText?
local function inspect(text)
	for _, word in ipairs(UNTOLD) do
		if text:find(word, 1, true) then return nil end
	end
	const names, isKnown = {}, {} ---@type string[], table<string, true>
	---@param name string
	local function add(name)
		if not isKnown[name] then names[#names + 1] = name end
		isKnown[name] = true
	end
	if not readDirectives(text, add) or not readQuestions(text, add) then return nil end
	return { digest = digest(text), names = names }
end

---@private
---@param file string
---@return lde.build.SourceText?
function ObjectStore:read(file)
	local known = self.texts[file]
	if known == nil then
		const text = fs.read(file)
		known = text and inspect(text) or false
		self.texts[file] = known
	end
	return known or nil
end

---@private
---@param file string
---@return boolean
function ObjectStore:isThere(file)
	local isThere = self.exists[file]
	if isThere == nil then
		isThere = fs.exists(file)
		self.exists[file] = isThere
	end
	return isThere
end

---@param flags string[]
---@param cwd string
---@return string[]? searched # Directories, absolute. nil if the flags do more than to compile.
---@return boolean hasDebugInformation
local function readFlags(flags, cwd)
	const searched = {} ---@type string[]
	local hasDebugInformation, index = false, 1
	while index <= #flags do
		const flag = assert(flags[index])
		for _, pattern in ipairs(UNKNOWN) do
			if flag:find(pattern) then return nil, false end
		end
		hasDebugInformation = hasDebugInformation or flag:find("^%-g") ~= nil and flag ~= "-g0"
		local dir = nil ---@type string?
		if SEARCHED[flag] then
			index += 1
			dir = flags[index]
		else
			for prefix in pairs(SEARCHED) do dir = dir or flag:sub(1, #prefix) == prefix and flag:sub(#prefix + 1) or nil end
		end
		if dir then searched[#searched + 1] = path.isAbsolute(dir) and dir or path.join(cwd, dir) end
		index += 1
	end
	return searched, hasDebugInformation
end

--- What the compiler does with its flags on this machine: `-###` prints that, and compiles nothing.
---@private
---@param flags string[]
---@param language string
---@param cwd string
---@param run fun(args: string[]): number?, string?, string?
---@return { text: string, searched: string[] }? # nil if objects cannot be kept.
function ObjectStore:getSettings(flags, language, cwd, run)
	const id = table.concat({ language, cwd, unpack(flags) }, "\n")
	if self.settings[id] ~= nil then return self.settings[id] or nil end
	self.settings[id] = false
	const searched, hasDebugInformation = readFlags(flags, cwd)
	if not searched then return nil end
	const args = { "-###" } ---@type string[]
	for _, flag in ipairs(flags) do args[#args + 1] = flag end
	for _, arg in ipairs({ "-c", "-x", language, "-", "-o", "-" }) do args[#args + 1] = arg end
	const code, _stdout, said = run(args)
	local text = said or ""
	if code ~= 0 or not text:find("clang version", 1, true) then return nil end

	local before = ""
	for word in text:gmatch('"([^"\n]*)"') do
		if INTERNAL[before] then searched[#searched + 1] = word end
		before = word
	end
	-- Where it is built is only in the information for debuggers.
	if not hasDebugInformation then text = text:gsub('"%-f%w+%-compilation%-dir=[^"]*"', "") end
	const settings = { text = text, searched = searched }
	self.settings[id] = settings
	return settings
end

---@param flags string[]
---@param source string # As the compiler gets it: `__FILE__` is that.
---@param cwd string
---@param run fun(args: string[]): number?, string?, string?
---@return lde.build.Compilation? # nil if its object cannot be kept.
function ObjectStore:begin(flags, source, cwd, run)
	const language = LANGUAGES[path.extension(source):lower()]
	if not language then return nil end
	const settings = self:getSettings(flags, language, cwd, run)
	const place = path.isAbsolute(source) and source or path.join(cwd, source)
	const text = settings and self:read(place)
	if not settings or not text then return nil end
	const key = digest(table.concat({ VERSION, self.compiler, settings.text, table.concat(flags, "\n"), source, text.digest }, "\0"))
	return { dir = path.join(self.dir, key:sub(1, 2), key), cwd = cwd, source = place, searched = settings.searched } --[[@as lde.build.Compilation]]
end

--- What a depfile names, as the compiler wrote it.
---@param rule string
---@return string[]
local function getFiles(rule)
	const files = {} ---@type string[]
	const list = rule:gsub("\\\r?\n", " "):match("^.-:%s(.*)$") or ""
	for word in list:gsub("\\ ", "\0"):gsub("%$%$", "$"):gmatch("[^%s]+") do files[#files + 1] = word:gsub("%z", " ") .. "" end
	return files
end

--- The state of all that was read, and of all places where it was looked for.
---@private
---@param compilation lde.build.Compilation
---@param rule string
---@return string? # nil if something of it is not there, or cannot be told.
function ObjectStore:getState(compilation, rule)
	const lines = {} ---@type string[]
	for _, name in ipairs(getFiles(rule)) do
		const file = path.isAbsolute(name) and name or path.join(compilation.cwd, name)
		const text = self:read(file)
		if not text then return nil end
		lines[#lines + 1] = name .. " " .. text.digest
		const beside = path.dirname(file)
		for _, included in ipairs(text.names) do
			if path.isAbsolute(included) then
				lines[#lines + 1] = self:isThere(included) and "+" or "-"
			else
				local places = self:isThere(path.join(beside, included)) and "+" or "-"
				for _, dir in ipairs(compilation.searched) do places ..= self:isThere(path.join(dir, included)) and "+" or "-" end
				lines[#lines + 1] = places
			end
		end
	end
	return #lines > 0 and digest(table.concat(lines, "\n")) or nil
end

---@param compilation lde.build.Compilation
---@param object string # Where to put it.
---@return { messages: string, rule: string }? # What the compiler said, and the depfile. nil if there is no such object.
function ObjectStore:get(compilation, object)
	for entry in fs.readdir(compilation.dir) or || -> nil do
		const state = entry.name:match("^(%x+)%.txt$")
		const size, length, rest = (state and fs.read(path.join(compilation.dir, entry.name)) or ""):match("^(%d+) (%d+)\n(.*)$")
		const rule = rest and rest:sub(1, tonumber(length)) or ""
		const file = path.join(compilation.dir, tostring(state) .. ".o")
		if rest and self:getState(compilation, rule) == state and tonumber(fs.stat(file)?.size) == tonumber(size) and fs.copy(file, object) then
			return { messages = rest:sub(tonumber(length) + 1), rule = rule }
		end
	end
	return nil
end

--- Whether the compiler has surely read what is there now: the user may have saved a file while it ran.
---@private
---@param compilation lde.build.Compilation
---@param rule string
---@param startedAt integer
---@return boolean
function ObjectStore:isUnchanged(compilation, rule, startedAt)
	for _, name in ipairs(getFiles(rule)) do
		const place = path.isAbsolute(name) and name or path.join(compilation.cwd, name)
		const file = fs.realpath(place) or place
		local isOwn = false
		for _, dir in ipairs(self.own) do isOwn = isOwn or file:sub(1, #dir + 1) == dir .. path.separator end
		if not isOwn and (tonumber(fs.stat(file)?.modifyTime) or startedAt) >= startedAt then return false end
	end
	return true
end

--- If it does not work, the next build has to compile again, and nothing else is wrong.
---@param compilation lde.build.Compilation
---@param object string
---@param rule string
---@param messages string
---@param startedAt integer
function ObjectStore:put(compilation, object, rule, messages, startedAt)
	const state, stat = self:getState(compilation, rule), fs.stat(object)
	if not state or not stat or not self:isUnchanged(compilation, rule, startedAt) then return end
	fs.mkdirAll(compilation.dir)
	const file = path.join(compilation.dir, state)
	const staged = file .. "-" .. system.uniqueSuffix()
	const isWritten = fs.copy(object, staged .. ".part") and fs.write(staged .. ".new", ("%d %d\n%s%s"):format(tonumber(stat.size), #rule, rule, messages))
	-- The text says that it is complete, so it comes last.
	if not isWritten or not fs.move(staged .. ".part", file .. ".o") or not fs.move(staged .. ".new", file .. ".txt") then
		fs.delete(staged .. ".part")
		fs.delete(staged .. ".new")
	end
end

return ObjectStore

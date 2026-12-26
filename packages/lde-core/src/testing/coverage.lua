--- Which lines of a package its tests ran, for `lde test --coverage`.
---
--- A hook runs at each line of the tests, millions of times. It is a C callback, so it makes no garbage: it finds
--- the lines of the file in a table and sets a byte. While there is a hook the JIT compiler of the tests is off.
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")

const findCodeLines = require("lde-core.testing.code-lines")

const LINE_EVENT = 4
const LUA_REGISTRYINDEX = -10000
const NOT_RUN, RUN = 48, 49 -- "0" and "1"
const MIN_SIZE = 1024

const Bytes = ffi.typeof("uint8_t[?]") --[[@as fun(size: integer): ffi.array<ffi.uint8_t>]]
const Address = ffi.typeof("uintptr_t")

--- A byte for each line of a file: RUN or NOT_RUN. Longer than the file, or grown when it is not.
---@class lde.coverage.Lines
---@field bytes ffi.array<ffi.uint8_t>
---@field size integer

--- What is used of the C API of LuaJIT, which lua-sys has no types for.
---@interface lde.coverage.Raw
---@field sethook fun(state: lua.raw.State, hook: unknown, mask: integer, count: integer): integer
---@field getinfo fun(thread: lua.raw.State, what: string, info: unknown): integer
---@field pushstring fun(thread: lua.raw.State, text: ffi.ptr<ffi.byte>)
---@field ref fun(thread: lua.raw.State, index: integer): integer

---@class lde.CoverageFile
---@field file string
---@field executable integer # Lines with code.
---@field covered integer # Those of them which ran.

---@class lde.Coverage
---@field private directories string[] # Files in these are covered, each ends with a separator.
---@field private baseDir string # What names of chunks are relative to, if they are.
---@field private files table<string, lde.coverage.Lines>
const Coverage = {}
Coverage.__index = Coverage

---@param size integer
---@return lde.coverage.Lines
local function newLines(size)
	const bytes = Bytes(size)
	ffi.fill(bytes, size, NOT_RUN)
	return { bytes = bytes, size = size }
end

---@param lines lde.coverage.Lines
---@param line integer
local function mark(lines, line)
	if line >= lines.size then
		const larger = newLines(line * 2)
		ffi.copy(larger.bytes, lines.bytes, lines.size)
		lines.bytes, lines.size = larger.bytes, larger.size
	end
	lines.bytes[line] = RUN
end

--- Its modules run from target/<name>, but a test may also load a file of src/.
---@param package lde.Package
---@return lde.Coverage
function Coverage.ofPackage(package)
	return setmetatable({
		directories = { package:getTargetDir() .. path.separator, package:getSrcDir() .. path.separator },
		baseDir = package:getDir(),
		files = {},
	}, Coverage)
end

---@private
---@param file string
---@return lde.coverage.Lines
function Coverage:linesOf(file)
	const lines = self.files[file] or newLines(MIN_SIZE)
	self.files[file] = lines
	return lines
end

---@private
---@param chunkName string
---@return lde.coverage.Lines? # Nothing for what is not code of the package.
function Coverage:linesOfChunk(chunkName)
	if chunkName:sub(1, 1) ~= "@" then return nil end
	const file = path.resolve(self.baseDir, chunkName:sub(2))
	for _, directory in ipairs(self.directories) do
		if file:sub(1, #directory) == directory then return self:linesOf(file) end
	end
	return nil
end

--- Runs code in a state, and notes which lines it runs.
---@param state lua.State
---@param run fun()
function Coverage:during(state, run)
	const guest = assert(state.L, "the state is closed") --[[@as lua.raw.State]]
	const raw = state.rt.raw --[[@as unknown]] --[[@as lde.coverage.Raw]]
	const known = {} ---@type table<integer, lde.coverage.Lines | false>

	---@param thread lua.raw.State
	---@param info { source: ffi.ptr<ffi.byte>, currentline: integer }
	local function hook(thread, info)
		raw.getinfo(thread, "S", info)
		const address = tonumber(ffi.cast(Address, info.source)) --[[@as integer]]
		local lines = known[address]
		if lines == nil then
			lines = self:linesOfChunk(ffi.string(info.source)) or false
			known[address] = lines
			-- The name stays where it is as long as the state has a reference to it.
			raw.pushstring(thread, info.source)
			raw.ref(thread, LUA_REGISTRYINDEX)
		end
		if lines then mark(lines, info.currentline) end
	end
	-- lua-sys declares the type once there is a state.
	const onLine = ffi.cast("lua_Hook", hook)

	state:jitOff()
	raw.sethook(guest, onLine, LINE_EVENT, 0)
	const isDone, err = pcall(run)
	raw.sethook(guest, nil, 0, 0)
	onLine:free()
	if not isDone then error(err, 0) end
end

--- As text, for another process: a digit for each line of each file, 1 if it ran.
---@return table<string, string>
function Coverage:export()
	const exported = {} ---@type table<string, string>
	for file, lines in pairs(self.files) do
		exported[file] = ffi.string(lines.bytes, lines.size):sub(2):gsub("0+$", "")
	end
	return exported
end

--- Adds what another process exported.
---@param exported table<string, string>
function Coverage:add(exported)
	for file, digits in pairs(exported) do
		const lines = self:linesOf(file)
		for line = 1, #digits do
			if digits:byte(line) == RUN then mark(lines, line) end
		end
	end
end

--- Includes files of the package which no test loaded.
---@return lde.CoverageFile[]
function Coverage:compute()
	const files = {} ---@type lde.CoverageFile[]
	const builtDir = assert(self.directories[1])
	for file in fs.scan(builtDir, "**/*.lua") do self:linesOf(path.resolve(builtDir, file)) end
	for file, lines in pairs(self.files) do
		-- A file which a test wrote and deleted has none.
		const codeLines = findCodeLines(fs.read(file) or "")
		local covered = 0
		for _, line in ipairs(codeLines) do
			if line < lines.size and lines.bytes[line] == RUN then covered += 1 end
		end
		if #codeLines > 0 then
			files[#files + 1] = { file = file, executable = #codeLines, covered = covered }
		end
	end
	return files
end

return Coverage

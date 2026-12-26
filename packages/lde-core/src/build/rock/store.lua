--- Compiled C modules of rocks, which all projects of a user share: a rock is compiled once, and a further project
--- gets a copy. What `lde compile` needs of them, their object files, stays in the store.
const fs = require("fs")
const path = require("path")
const util = require("util")

const cache = require("lde-core.fetch.cache")
const compiler = require("lde-core.native.compiler")
const dirs = require("lde-core.home.dirs")
const library = require("lde-build.library")
const uniqueSuffix = require("util.system").uniqueSuffix

const store = {}

--- To be increased when the same options lead to other files than before.
const VERSION = "1"

---@param options lde.build.LibraryOptions
---@return string
local function getKey(options)
	const parts = { VERSION, compiler.describe(options.compiler), path.basename(options.output) } ---@type string[]
	for _, list in ipairs({ options.compile, options.sources, options.getLinkArguments({}, "") }) do
		parts[#parts + 1] = table.concat(list, "\n")
	end
	return util.hash(table.concat(parts, "\n\n"))
end

---@param from string
---@param to string
---@return string? err
local function copy(from, to)
	const isCopied = fs.copy(library.getList(from), library.getList(to)) and fs.copy(from, to)
	return not isCopied and "failed to copy " .. from .. " to " .. to or nil
end

--- A library which was compiled before.
---@param from string
---@param to string
---@return lde.build.Pending
local function reuse(from, to)
	fs.mkdirAll(path.dirname(library.getList(to)))
	const err = copy(from, to)
	return { poll = || -> true, finish = || -> err == nil, stderr = err or "" }
end

--- Compiles a library, unless that was done before with the same options.
---@param options lde.build.LibraryOptions
---@param sourceDir string? # Of the rock. nil if it uses libraries of the system: these may change.
---@param name string # What to call it in the store.
---@return lde.build.Pending
function store.start(options, sourceDir, name)
	if not sourceDir or not dirs.isShared(sourceDir) then return library.start(options) --[[@as lde.build.Pending]] end
	const dir = path.join(dirs.getCacheDir(), "native", dirs.sanitize(name) .. "-" .. getKey(options))
	const output = options.output
	const stored = path.join(dir, path.basename(output))
	if cache.isComplete(dir) then return reuse(stored, output) end

	-- No lock: a process which waits for one could keep another one from going on. If two compile the same, the
	-- first one's files are taken.
	const staged = dir .. ".tmp" .. uniqueSuffix()
	fs.mkdirAll(staged)
	options.output = path.join(staged, path.basename(output))
	const job = library.start(options)
	const pending = { poll = || -> job:poll(), stderr = "" }
	function pending.finish()
		local isDone = job:finish()
		pending.stderr = job.stderr
		if isDone then
			-- It has the paths of the object files, which move now.
			const list = library.getList(options.output)
			const text = assert(fs.read(list)):gsub(staged:gsub("%W", "%%%0"), (dir:gsub("%%", "%%%%")))
			const err = not (fs.write(list, text) and cache.publish(staged, dir)) and "failed to write " .. dir
				or copy(stored, output)
			if err then isDone, pending.stderr = false, err end
		end
		fs.rmdir(staged)
		return isDone
	end
	fs.mkdirAll(path.dirname(library.getList(output)))
	return pending
end

return store

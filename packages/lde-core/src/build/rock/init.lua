--- Builds a package of LuaRocks with the backend its rockspec names.
const fs = require("fs")
const path = require("path")
const util = require("util")

const errors = require("lde-core.base.error")
const files = require("lde-core.build.rock.files")
const installEntry = require("lde-core.build.rock.entry")
const links = require("lde-core.build.rock.links")
const patches = require("lde-core.build.rock.patches")
const programs = require("lde-core.build.rock.programs")
const newContext = require("lde-core.build.rock.context").new
const mingw = require("lde-core.native.mingw")
const toolchain = require("lde-core.native.toolchain")

const rocks = {}

const STAMP_FILE = ".lde-built"

--- Its files are among those of others, so only a list can say which they are.
const LIST_FILE = ".lde-files"

--- To be increased when rocks are built in another way. The version of lde would not do: several of them share a
--- rock, and would build it again and again.
const STAMP_VERSION = "8"

const BACKENDS = { ---@type table<string, string>
	builtin = "builtin", module = "builtin", none = "builtin", prebuilt = "builtin", make = "make", cmake = "cmake", command = "command",
}

--- Adds the hash of a file, or of each file in a directory.
---@param into string[]
---@param dir string
---@param source string
local function addHashes(into, dir, source)
	if source:find("^https?://") then return end
	const place = path.isAbsolute(source) and source or path.join(dir, source)
	if fs.isdir(place) then
		for file in fs.scan(place, "**") do into[#into + 1] = util.hash(fs.read(path.join(place, file)) or "") end
		return
	end
	const content = fs.read(place)
	if content then into[#into + 1] = util.hash(content) end
end

--- What the built rock depends on: the rockspec, the files it names, and the target.
---@param rock lde.Rock
---@return string
function rocks.getStamp(rock)
	const hashes = {} ---@type string[]
	for _, sources in ipairs({ rock.files.modules, rock.files.scripts, rock.files.luaFiles, rock.files.libraries,
		rock.spec.build and rock.spec.build.copy_directories or {}, rock:isBuiltin() and { "lua" } or {} }) do
		for _, source in pairs(sources) do addHashes(hashes, rock.dir, source) end
	end
	for _, module in pairs(rock.files.nativeModules) do
		const sources = module.sources
		for _, source in ipairs(type(sources) == "string" and { sources } or sources --[[@as string[] ]]) do
			addHashes(hashes, rock.dir, source)
		end
	end
	table.sort(hashes)
	return util.hash(table.concat({ rock.text, STAMP_VERSION, jit.version, toolchain.getTargetKey(),
		table.concat(hashes, ",") }, "\n"))
end

---@param outputDir string
---@return string[] # Relative to the modules. Some are directories.
function rocks.getFiles(outputDir)
	const list = {} ---@type string[]
	for file in (fs.read(path.join(outputDir, LIST_FILE)) or ""):gmatch("[^\n]+") do list[#list + 1] = file end
	return list
end

---@param outputDir string
---@param stamp string
---@return boolean
function rocks.isBuilt(outputDir, stamp)
	if fs.read(path.join(outputDir, STAMP_FILE)) ~= stamp then return false end
	for _, file in ipairs(rocks.getFiles(outputDir)) do
		if not fs.exists(path.join(path.dirname(outputDir), file)) then return false end
	end
	return true
end

---@param outputDir string
---@return boolean
function rocks.isRock(outputDir) return fs.exists(path.join(outputDir, STAMP_FILE)) end

--- Removes what a rock has installed. Its directory may also have modules of others: `luacov/reporter/x.lua` is not of
--- luacov.
---@param outputDir string
function rocks.remove(outputDir)
	const modulesDir = path.dirname(outputDir)
	fs.rmdir(path.join(modulesDir, ".tree", "lib", "luarocks", "rocks-5.1", path.basename(outputDir)))
	const directories = { outputDir } ---@type string[]
	for _, file in ipairs(rocks.getFiles(outputDir)) do
		const place = path.normalize(path.join(modulesDir, file))
		if place:sub(1, #modulesDir) == modulesDir then
			if fs.isdir(place) and not fs.islink(place) then fs.rmdir(place) else fs.delete(place) end
			local dir = path.dirname(place)
			while #dir > #modulesDir do
				directories[#directories + 1] = dir
				dir = path.dirname(dir)
			end
		end
	end
	const entries = fs.isdir(outputDir) and fs.readdir(outputDir)
	if entries then
		-- Its programs, which have no extension that a module could have.
		for entry in entries do
			const extension = path.extension(entry.name)
			if entry.type == "file" and extension ~= "lua" and extension ~= "so" and extension ~= "dll" and extension ~= "tl" then
				fs.delete(path.join(outputDir, entry.name))
			end
		end
	end
	table.sort(directories, |one, other| -> #one > #other)
	for _, dir in ipairs(directories) do
		const left = fs.isdir(dir) and fs.readdir(dir)
		if left and not left() then fs.rmdir(dir) end
	end
end

--- For the web, only a rock with something to compile needs the compiler.
---@param rock lde.Rock
---@return string? err
local function prepareCompiler(rock)
	if toolchain.getTarget()?.kind ~= "web" or not rock:needsCompiler() then return nil end
	const isReady, err = pcall(require("lde-core.native.wasmcc").ensure)
	return not isReady and errors.message(err) or nil
end

---@param package lde.Package
---@param rock lde.Rock
---@param outputDir string
---@param stamp string
---@return boolean? isDone
---@return string? err
---@return lde.build.Deferred? deferred # If compilers are still running.
function rocks.build(package, rock, outputDir, stamp)
	-- Both become a part of a path.
	for _, part in ipairs({ rock.spec.package or "", rock.spec.version or "" }) do
		if part:find("[/\\]") or part == ".." then return nil, "Not a name or a version of a rock: " .. part end
	end
	rocks.remove(outputDir)
	fs.mkdirAll(outputDir)
	const compilerError = prepareCompiler(rock)
	if compilerError then return nil, compilerError end
	const hasStage = not rock:isBuiltin()
	if hasStage then mingw.ensureTools() end
	const context, contextError = newContext(package, rock, outputDir)
	if not context then return nil, contextError end
	if hasStage then files.createStage(context) end
	if hasStage and context.platform ~= "web" then programs.publish(context.modulesDir, context.shims?.interpreter) end
	const build = context.build
	const hasCopy = hasStage or build.patches ~= nil or build.extra_files ~= nil
	if hasCopy then
		-- All projects share the source. What a makefile leaves there would be used by the next one.
		context.dir = path.join(outputDir, ".source")
		if not files.copySource(rock.dir, context.dir) then return nil, "Cannot copy the source to " .. context.dir end
		const patchError = patches.prepare(context.dir, build)
		if patchError then return nil, patchError end
	end

	---@return boolean?
	---@return string? err
	local function finish()
		if hasStage then files.installStage(context) end
		const err = files.installDeclared(context) or installEntry(context)
		if err then return nil, err end
		if hasStage then links.keep(context) end
		fs.write(path.join(outputDir, LIST_FILE), table.concat(context.installed, "\n") .. "\n")
		if hasCopy then fs.rmdir(context.dir) end
		fs.rmdir(path.join(outputDir, ".lde-tmp"))
		fs.write(path.join(outputDir, STAMP_FILE), stamp)
		return true
	end

	const backend = require("lde-core.build.rock.backend." .. (BACKENDS[rock.buildType] or "custom")) --[[@as lde.build.RockBackend]]
	const hasRun, isDone, err, deferred = pcall(backend.run, context)
	-- The user may not have allowed it.
	if not hasRun then return nil, errors.message(isDone) end
	if not deferred then
		if not isDone then return nil, err end
		return finish()
	end
	const compile = deferred.finalize
	deferred.finalize = function()
		const isCompiled, compileError = compile()
		if not isCompiled then return nil, compileError end
		return finish()
	end
	return nil, nil, deferred
end

return rocks

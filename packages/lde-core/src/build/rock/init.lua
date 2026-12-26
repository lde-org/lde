--- Builds a package of LuaRocks with the backend its rockspec names.
const fs = require("fs")
const path = require("path")
const util = require("util")

const files = require("lde-core.build.rock.files")
const newContext = require("lde-core.build.rock.context").new
const toolchain = require("lde-core.native.toolchain")

const rocks = {}

const STAMP_FILE = ".lde-built"

--- To be increased when rocks are built in another way. The version of lde would not do: several of them share a
--- rock, and would build it again and again.
const STAMP_VERSION = "3"

const BACKENDS = { ---@type table<string, string>
	builtin = "builtin", module = "builtin", none = "builtin", make = "make", cmake = "cmake", command = "command",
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
		rock.spec.build and rock.spec.build.copy_directories or {} }) do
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
---@param stamp string
---@return boolean
function rocks.isBuilt(outputDir, stamp)
	return fs.read(path.join(outputDir, STAMP_FILE)) == stamp
end

--- For the web, only a rock with something to compile needs the compiler.
---@param rock lde.Rock
---@return string? err
local function prepareCompiler(rock)
	if toolchain.getTarget()?.kind ~= "web" or not rock:hasBuildDependencies() then return nil end
	const isReady, err = pcall(require("lde-core.native.wasmcc").ensure)
	return not isReady and require("lde-core.base.error").message(err) or nil
end

---@param rock lde.Rock
---@param outputDir string
---@param stamp string
---@return boolean? isDone
---@return string? err
---@return lde.build.Deferred? deferred # If compilers are still running.
function rocks.build(rock, outputDir, stamp)
	fs.rmdir(outputDir)
	fs.mkdirAll(outputDir)
	const compilerError = prepareCompiler(rock)
	if compilerError then return nil, compilerError end
	const context, contextError = newContext(rock, outputDir)
	if not context then return nil, contextError end

	---@return boolean?
	---@return string? err
	local function finish()
		const err = files.installDeclared(context)
		if err then return nil, err end
		fs.write(path.join(outputDir, STAMP_FILE), stamp)
		return true
	end

	const backend = require("lde-core.build.rock.backend." .. (BACKENDS[rock.buildType] or "custom")) --[[@as lde.build.RockBackend]]
	const isDone, err, deferred = backend.run(context)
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

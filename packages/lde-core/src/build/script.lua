--- Runs the build.lua of a package, in a Lua state of its own.
const env = require("env")
const fs = require("fs")
const path = require("path")

const environment = require("lde-core.build.environment")
const link = require("lde-core.build.link")
const featureFlags = require("lde-core.package.features")
const run = require("lde-core.run.package")
const toolchain = require("lde-core.native.toolchain")

const script = {}

const LIBRARY_FILE = jit.os == "Windows" and "?.dll" or jit.os == "OSX" and "?.dylib" or "?.so"

---@param modulesDir string
---@param alias string
---@return string
local function locate(modulesDir, alias)
	const place = path.join(modulesDir, alias)
	return link.getSource(place) or place
end

--- Where the dependencies which a build script may use really are, by their alias. A build may keep these paths, and
--- be used by other projects than this one. An optional one which no feature
--- turns on is left out. Those for development are only there for the package that is worked on.
---@param package lde.Package
---@param modulesDir string # Where the project has them.
---@return table<string, string>
function script.getDependencyDirs(package, modulesDir)
	const enabled = featureFlags.enabledDependencies(featureFlags.of(package), package:getFeatures())
	const dirs = {} ---@type table<string, string>
	for alias, info in pairs(package:getDependencies()) do
		if not info.optional or enabled[alias] then dirs[alias] = locate(modulesDir, alias) end
	end
	for alias, info in pairs(package:getDevDependencies()) do
		const dir = path.join(modulesDir, alias)
		if (not info.optional or enabled[alias]) and fs.exists(dir) then dirs[alias] = locate(modulesDir, alias) end
	end
	return dirs
end

--- A build script may load the dependencies it declares, so the directory they are in comes first.
---@param package lde.Package
---@param modulesDir string
---@return string luaPath
---@return string libraryPath
local function getSearchPaths(package, modulesDir)
	const luaPath, libraryPath = run.getLuaPaths(package)
	return table.concat({ path.join(modulesDir, "?.lua"), path.join(modulesDir, "?", "init.lua"), luaPath }, ";"),
		path.join(modulesDir, LIBRARY_FILE) .. ";" .. libraryPath
end

---@param outputDir string
---@param compiler string
---@return table<string, string>
local function getVariables(outputDir, compiler)
	const variables = {
		LDE_OUTPUT_DIR = outputDir,
		LPM_OUTPUT_DIR = outputDir,
		CC = toolchain.getCCCommand(),
		MAKE = toolchain.getMakeBin(),
	}
	const searchPath = env.var("PATH")
	const compilerDir = path.dirname(compiler)
	if jit.os == "Windows" and searchPath and not searchPath:find(compilerDir, 1, true) then
		variables.PATH = compilerDir .. ";" .. searchPath
	end
	return variables
end

--- Not in the options themselves, as loading the module takes time.
---@return string
local function ensureWasm() return require("lde-core.native.wasmcc").ensure() end

---@param package lde.Package
---@param outputDir string
---@param dependencies table<string, string>
---@param compiler string
---@param capture lde.buildLog.Capture?
---@return lde.build.Options
local function getBuildOptions(package, outputDir, dependencies, compiler, capture)
	const target, config = toolchain.getTarget(), package:readConfig()
	return {
		manifest = {
			name = config.name, version = config.version or "0.0.0",
			description = config.description, license = config.license, authors = config.authors or {},
		},
		outDir = outputDir,
		compiler = compiler,
		target = toolchain.getTargetTriple(),
		targetFlag = toolchain.getTargetFlag(),
		isWindows = (target and target.platform == "windows") or (not target and jit.os == "Windows"),
		captureLog = capture,
		features = package:getFeatures(),
		dependencies = dependencies,
		-- This may download LuaJIT, which a build script without C code does not need.
		getLuajitDir = || -> assert(require("lde-core.native.builder").get():getLuajitPath(target, compiler)),
		ensureWasm = target?.kind == "web" and ensureWasm or nil,
	}
end

--- With `capture`, what the script prints goes there and not to the terminal.
---@param package lde.Package
---@param outputDir string
---@param dependencies table<string, string> # See `getDependencyDirs`.
---@param modulesDir string
---@param capture lde.buildLog.Capture?
---@return boolean isDone
---@return string? err
function script.run(package, outputDir, dependencies, modulesDir, capture)
	const source = fs.read(package:getBuildScriptPath())
	if not source then return false, "Could not read build script: " .. package:getBuildScriptPath() end
	fs.mkdirAll(outputDir)
	if fs.isdir(package:getSrcDir()) then fs.copy(package:getSrcDir(), outputDir) end

	const compiler = toolchain.getCCBin()
	const luaPath, libraryPath = getSearchPaths(package, modulesDir)
	const state = require("lua-sys").new()
	const isDone, err = environment.run(getVariables(outputDir, compiler), package:getDir(), function()
		const globals = state:globals() --[[@as { package: { path: string, cpath: string }, print: fun(...: unknown) }]]
		globals.package.path, globals.package.cpath = luaPath, libraryPath
		const output = capture
		if output then
			globals.print = function(...)
				const parts = {} ---@type string[]
				for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
				output:append(table.concat(parts, "\t") .. "\n")
			end
		end
		const options = getBuildOptions(package, outputDir, dependencies, compiler, capture)
		require("lde-build.guest").install(state --[[@as unknown]] --[[@as lde.build.GuestState]], require("lde-build.build").new(options))
		state:eval(source)
	end)
	state:close()
	if isDone then return true end
	return false, require("lde-core.base.error").message(err)
end

return script

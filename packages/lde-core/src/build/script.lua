--- Runs the build.lua of a package, in a Lua state of its own.
const fs = require("fs")
const env = require("env")
const json = require("json")
const path = require("path")

const buildRock = require("lde-core.build.rock")
const toolchain = require("lde-core.native.toolchain")

---@param pkg lde.Package
---@param outputDir string
---@param captureLog lde.buildLog.Capture? # non-nil in compact mode: guest print + sh/cc output is captured (hidden) instead of streamed
---@param deps table<string, string>? # alias -> absolute output dir of each direct dependency
local function runScript(pkg, outputDir, captureLog, deps)
	-- Need cwd to exist for createprocess to successfully execute
	fs.mkdirAll(outputDir)

	if fs.isdir(pkg:getSrcDir()) then
		fs.copy(pkg:getSrcDir(), outputDir)
	end

	const buildScriptPath = pkg:getBuildScriptPath()
	if not fs.exists(buildScriptPath) then
		return nil, "No build script found: " .. buildScriptPath
	end

	const source = fs.read(buildScriptPath)
	if not source then
		return nil, "Could not read build script: " .. buildScriptPath
	end

	const lua = require("lua-sys")
	const Instance = require("lde-build.build")

	local luaPath, luaCPath = require("lde-core.run.package").getLuaPaths(pkg)
	-- A build script may require the dependencies it declares. They are where the install put
	-- them: the package's own target/ when it is the project, its consumer's when it is being
	-- installed as a dependency, so their directories lead the search.
	const depRoots, seenRoot = {}, {}
	for _, dir in pairs(deps or {}) do
		const root = path.dirname(dir)
		if not seenRoot[root] then
			seenRoot[root] = true
			depRoots[#depRoots + 1] = root
		end
	end
	table.sort(depRoots)
	const libSuffix = jit.os == "Windows" and "?.dll" or jit.os == "OSX" and "?.dylib" or "?.so"
	for index = #depRoots, 1, -1 do
		const root = depRoots[index]
		luaPath = path.join(root, "?.lua") .. ";" .. path.join(root, "?", "init.lua") .. ";" .. luaPath
		luaCPath = path.join(root, libSuffix) .. ";" .. luaCPath
	end
	local state = lua.new()
	const g     = state:globals() --[[@as { package: { path: string?, cpath: string? }, [any]: any }]]
	g.package.path  = luaPath
	g.package.cpath = luaCPath

	-- Compact mode: guest print() output joins the captured build log instead
	-- of the terminal (build:sh/build:cc capture their own subprocess output).
	if captureLog then
		g.print = function(...)
			local parts = {}
			for i = 1, select("#", ...) do
				parts[i] = tostring(select(i, ...))
			end
			captureLog:append(table.concat(parts, "\t") .. "\n")
		end
	end

	-- Capture the environment values this function overrides, raw (nil when
	-- unset), so the restore below puts back exactly what was there. Restoring
	-- an unset variable to "" leaves an empty-but-defined variable behind, and
	-- an empty MAKE makes every later cmake/make child in this process fail
	-- silently: `cmake --build` on a perfectly fine build dir prints
	-- "gmake: s: No such file or directory" and exits 0 without building.
	const oldOutputDir = env.var("LDE_OUTPUT_DIR")
	const oldLpmOutputDir = env.var("LPM_OUTPUT_DIR")
	const oldCC = env.var("CC")
	const oldMAKE = env.var("MAKE")
	const oldPATH = env.var("PATH")

	-- Set LDE_OUTPUT_DIR so build scripts can read it via os.getenv
	env.set("LDE_OUTPUT_DIR", outputDir)
	env.set("LPM_OUTPUT_DIR", outputDir)

	-- Expose the C compiler and make binaries and, on Windows, prepend the
	-- toolchain bin dir to PATH so child processes spawned by build:sh()
	-- (cmake, ninja, make, sh, etc.) can find them. Under --target the CC env
	-- var and build:cc() use the cross compiler so build.lua C code compiles
	-- for the target platform.
	local ccBin = toolchain.getCCBin()
	const ccCommand = toolchain.getCCCommand()
	const makeBin = toolchain.getMakeBin()
	env.set("CC", ccCommand)
	env.set("MAKE", makeBin)
	if jit.os == "Windows" then
		local mingwBinDir = path.dirname(ccBin)
		if oldPATH and not oldPATH:find(mingwBinDir, 1, true) then
			env.set("PATH", mingwBinDir .. ";" .. oldPATH)
		end
	end

	-- Inject lde-build instance into the guest state: build:cc() gets the
	-- cross compiler, build.target reports the triple being built for, and
	-- build:feature(name) reports which feature flags are on for this package.
	-- Lazy: a pure-Lua build script never resolves (or downloads) a LuaJIT dist;
	-- the first shared link does.
	local function stubLib()
		const luajitPath = assert(require("lde-core.native.builder").get():getLuajitPath(toolchain.getTarget(), ccBin))
		return path.join(luajitPath, "lib", "liblde_stub.a")
	end
	-- The build script's state only passes on errors which are strings.
	local function ensureWasm()
		const ok, result = pcall(require("lde-core.native.wasmcc").ensure)
		if not ok then error(tostring(result), 0) end
		return result
	end
	const isWeb = toolchain.getTarget()?.kind == "web"
	Instance.setup(state, outputDir, ccBin, toolchain.getTargetTriple(), toolchain.getTargetFlag(), captureLog, pkg:getFeatures(),
		stubLib, pkg:getName(), deps, isWeb and ensureWasm or nil)

	local cwd = pkg:getDir()
	const oldCwd = env.cwd()
	env.chdir(cwd)

	local ok, err = pcall(state.eval, state, source)

	env.chdir(oldCwd)
	env.set("LDE_OUTPUT_DIR", oldOutputDir)
	env.set("LPM_OUTPUT_DIR", oldLpmOutputDir)
	env.set("CC", oldCC)
	env.set("MAKE", oldMAKE)
	if jit.os == "Windows" then env.set("PATH", oldPATH) end
	state:close()

	return ok, err
end

---@param package lde.Package
---@param outputDir string
---@param captureLog lde.buildLog.Capture? # non-nil in compact mode: build output is captured (hidden) and dumped to a temp file on failure
---@param deps table<string, string>? # alias -> absolute output dir of each direct dependency; nil reads LDE_DEPS (the __build-pkg worker)
---@return boolean? ok
---@return string? err
---@return lde.install.DeferredBuild? deferred # non-nil when the build spawned async native compiles
local function run(package, outputDir, captureLog, deps)
	if deps == nil then
		local encoded = env.var("LDE_DEPS")
		if encoded ~= nil and encoded ~= "" then
			local ok, decoded = pcall(json.decode, encoded)
			if ok and type(decoded) == "table" then deps = decoded end
		end
	end
	if package.rock then return buildRock(package.rock, outputDir) end
	return runScript(package, outputDir, captureLog, deps)
end

return run

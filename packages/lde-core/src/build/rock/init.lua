--- Builds a package of LuaRocks with the build backend its rockspec names.
const fs = require("fs")
const env = require("env")
const path = require("path")
const rocked = require("rocked")
const util = require("util")

const builder = require("lde-core.native.builder")
const toolchain = require("lde-core.native.toolchain")
const external = require("lde-core.build.rock.external")
const vars = require("lde-core.build.rock.vars")

---@class lde.rockspec.BuildContext
---@field dir string # rock source dir
---@field modulesDir string # <rock>/target
---@field outputDir string # <rock>/target/<name>
---@field stampFile string
---@field buildStamp string
---@field spec rocked.raw.Output
---@field buildType string
---@field luajitPath string
---@field stdVars table<string, string>
---@field extVars table<string, string>
---@field makePath fun(p: string): string
---@field subst fun(s: string): string
---@field toolchainEnv fun(): table<string, string>?
---@field exportFPic boolean
---@field modules table<string, string>
---@field nativeModules table<string, lde.rockspec.NativeModuleSpec>
---@field binScripts table<any, string>
---@field installLuaFiles table<any, string>
---@field installLibFiles table<any, string>

---@param rock lde.Rock
---@return string
local function stampOf(rock)
	-- The stamp covers the rockspec text, the build-logic version, the compile
	-- target, and the rock's own sources: the rockspec text alone does not change
	-- when a user edits src/, and serving stale build output on the next `lde
	-- run`/`lde test` is a silent trap.
	--
	-- The running lde version cannot be used here: the shared tar cache is built
	-- by processes whose project may or may not have lde.version on its package
	-- path (the monorepo runner starts one per package), so the same rock got two
	-- different stamps and every process rebuilt it under the last one's reader.
	-- Bump this when the build output layout or the backend semantics change.
	const BUILD_STAMP_VERSION = 3 -- ldesym1: dev modules link liblde_stub.a
	local sourceHash = {} ---@type string[]
	---@param rel string # package-relative path of a file or directory
	local function stampSource(rel)
		if rel:match("^https?://") then return end -- remote sources are fetched per build
		const p = path.isAbsolute(rel) ? rel : path.join(rock.dir, rel)
		if fs.isdir(p) then
			for f in fs.scan(p, "**") do
				local c = fs.read(path.join(p, f))
				if c then sourceHash[#sourceHash + 1] = util.hash(c) end
			end
		else
			local c = fs.read(p)
			if c then sourceHash[#sourceHash + 1] = util.hash(c) end
		end
	end
	for _, src in pairs(rock.modules) do stampSource(src) end
	for _, m in pairs(rock.nativeModules) do
		local srcs = m.sources
		if type(srcs) == "string" then srcs = { srcs } end ---@cast srcs -string
		for _, s in ipairs(srcs or {}) do stampSource(s) end
	end
	for _, src in pairs(rock.binScripts) do stampSource(src) end
	for _, src in pairs(rock.installLuaFiles) do stampSource(src) end
	for _, src in pairs(rock.installLibFiles) do stampSource(src) end
	for _, copyDir in ipairs(rock.spec.build and rock.spec.build.copy_directories or {}) do stampSource(copyDir) end
	table.sort(sourceHash)
	return util.hash(rock.text .. "\n" .. tostring(BUILD_STAMP_VERSION)
		.. "\n" .. tostring(jit.version) .. "\n" .. toolchain.getTargetKey()
		.. "\n" .. table.concat(sourceHash, ","))
end

--- With the compiler that comes with lde on Windows, what it runs has to be found as well.
---@return table<string, string>?
local function toolchainEnv()
	const mingwBin = vars.ensureMingw()
	return mingwBin and { PATH = mingwBin .. ";" .. (env.var("PATH") or "") } or nil
end

---@param rock lde.Rock
---@param outputDir string
---@return boolean? ok
---@return string? err
---@return lde.install.DeferredBuild?
local function buildRock(rock, outputDir)
	const dir, spec, buildType, nativeModules = rock.dir, rock.spec, rock.buildType, rock.nativeModules
	const buildStamp = stampOf(rock)
	if not fs.isdir(outputDir) then fs.mkdirAll(outputDir) end

	const stampFile = path.join(outputDir, ".lde-built")
	if fs.exists(stampFile) and fs.read(stampFile) == buildStamp then
		return true
	end

	-- Rebuilding (new rockspec/source): start from a clean output dir, exactly
	-- once, here, rather than on every pkg:build() call. A concurrent loader
	-- keeps the tree it resolved, and a second build only re-enters after the
	-- new stamp is written.
	if fs.isdir(outputDir) then
		fs.rmdir(outputDir)
		fs.mkdirAll(outputDir)
	end

	-- Only rocks with something to compile need the compiler for the web.
	if toolchain.getTarget()?.kind == "web" and (next(nativeModules) ~= nil or buildType ~= "builtin" and buildType ~= "module"
			and buildType ~= "none") then
		const hasCompiler, ccErr = pcall(require("lde-core.native.wasmcc").ensure)
		if not hasCompiler then return nil, tostring(ccErr) end
	end

	local extVars = {}
	if spec.external_dependencies then
		const extErr = external.resolve(spec.external_dependencies, extVars, spec.package or "?")
		if extErr then return nil, extErr end
	end

	const modulesDir = path.dirname(outputDir)
	const makePath = vars.makePathFn()
	const luajitPath = assert(builder.get():getLuajitPath(toolchain.getTarget()))
	const stdVars = vars.standard(modulesDir, luajitPath, makePath)
	for k, v in pairs(extVars) do stdVars[k] = v end

	const exportFPic = vars.exportFPic()
	-- Always exported, empty on Windows: a build command may read CFLAGS
	-- unconditionally (LuaRocks exports it the same way).
	stdVars.CFLAGS = exportFPic and "-fPIC" or ""

	---@type lde.rockspec.BuildContext
	const ctx = {
		dir = dir,
		modulesDir = modulesDir,
		outputDir = outputDir,
		stampFile = stampFile,
		buildStamp = buildStamp,
		spec = spec,
		buildType = buildType,
		luajitPath = luajitPath,
		stdVars = stdVars,
		extVars = extVars,
		makePath = makePath,
		subst = vars.substFn(stdVars),
		toolchainEnv = toolchainEnv,
		exportFPic = exportFPic,
		modules = rock.modules,
		nativeModules = nativeModules,
		binScripts = rock.binScripts,
		installLuaFiles = rock.installLuaFiles,
		installLibFiles = rock.installLibFiles,
	}

	if buildType == "make" then
		return require("lde-core.build.rock.backend.make").run(ctx)
	elseif buildType == "cmake" then
		return require("lde-core.build.rock.backend.cmake").run(ctx)
	elseif buildType == "builtin" or buildType == "module" or buildType == "none" then
		return require("lde-core.build.rock.backend.builtin").run(ctx)
	elseif buildType == "command" then
		return require("lde-core.build.rock.backend.command").run(ctx)
	end

	-- Custom build backend (e.g. rust-mlua): LuaRocks loads a module named
	-- luarocks.build.<type> from the luarocks-build-<type> rock (installed via
	-- build_dependencies) and calls driver.run().
	const prevDir = env.cwd()
	env.chdir(dir)
	const r1, r2, r3 = pcall(rocked.runBackend, buildType, {
		name = spec.package,
		version = spec.version,
		build = spec.build,
		variables = stdVars,
	}, {
		cwd = dir,
		libDir = modulesDir,
		packagePath = path.join(modulesDir, "?.lua") .. ";" .. path.join(modulesDir, "?", "init.lua"),
		cpath = path.join(modulesDir, "?.so") .. ";" .. path.join(modulesDir, "?.dll") .. ";" .. path.join(modulesDir, "?.dylib"),
	})
	env.chdir(prevDir)
	if not r1 then
		return nil, "Build error: " .. tostring(r2)
	end
	if not r2 then
		return nil, "Build error: " .. (r3 or "unknown error")
	end

	fs.write(stampFile, buildStamp)
	return true
end

return buildRock

-- Locked on demand: only dependency reads and installs touch the lockfile.
const Lockfile = require("util").lazy(|| -> require("lde-core.lockfile"))

const safeJson = require("lde-core.util.json")
const errors = require("lde-core.error")

const toolchain = require("lde-core.global.toolchain")
const gitCache = require("lde-core.global.git")
const archiveCache = require("lde-core.global.archive")

const fs = require("fs")
const json = require("json")
const env = require("env")
const path = require("path")
const process = require("process")

---@class lde.Package
---@field dir string
---@field readConfig (fun(): table?)?
---@field cachedConfig lde.Package.Config?
---@field cachedConfigMtime number?
---@field buildfn (fun(pkg: lde.Package, outputDir: string): boolean?, string?, lde.install.DeferredBuild?)?
---@field hasBuildDeps boolean? # false = pure-Lua builtin install that never reads dependency build outputs
---@field isRockspec boolean? # true when opened from a *.rockspec (no lde.json)
---@field rockspecData rocked.raw.Output? # parsed rockspec, when isRockspec
---@field features string[]? # enabled feature flags (see Package:setFeatures)
---@field Config lde.Package.ConfigClass # the config module table
---@field build fun(package: lde.Package, destinationPath: string?, opts: { async: boolean? }?): boolean?, lde.install.DeferredBuild?
const Package = {}
Package.__index = Package

-- Add this since files in . will want access to the `Package` class.
package.loaded[(...)] = Package

Package.Config = require("lde-core.package.config")

---@param dir string
local function configPathAtDir(dir)
	const legacyPath = path.join(dir, "lpm.json")
	if fs.exists(legacyPath) then
		return legacyPath
	end

	return path.join(dir, "lde.json")
end

--- Resolve the directory a package should be opened from. Returns an error
--- when the caller falls back to the current working directory but it no
--- longer exists (e.g. the shell's cwd was deleted while it was open), since
--- env.cwd() returns nil there and downstream path joins would crash.
---@param dir string?
---@return string?, string? # resolved directory, or nil + error message
local function resolveDir(dir)
	if dir then return dir, nil end

	local cwd = env.cwd()
	if not cwd then
		return nil, "Current working directory no longer exists (it may have been deleted)"
	end

	return cwd, nil
end

--- The manifest spells a dependency's source package name `package`, while the
--- runtime config (install, update, resolve, lockfile merge) reads `name`.
--- Normalize every dependency entry once, on load, so there is a single
--- canonical key downstream. An explicit `name` wins when both are present.
---@param conf lde.Package.Config
local function normalizeDependencyAliases(conf)
	if type(conf) ~= "table" then return end

	for _, deps in pairs({ conf.dependencies, conf.devDependencies }) do
		if type(deps) == "table" then
			for _, dep in pairs(deps) do
				if type(dep) == "table" and dep.package ~= nil then
					-- Decoded tables carry an ordered key slice; plain assignment
					-- would drop `name` and emit `package = null` on re-encode.
					if dep.name == nil then json.addField(dep, "name", dep.package) end
					json.removeField(dep, "package")
				end
			end
		end
	end
end

function Package:getDir() return self.dir end

function Package:getBuildScriptPath() return path.join(self.dir, "build.lua") end


function Package:getModulesDir() return path.join(self.dir, "target") end

function Package:getTargetDir() return path.join(self:getModulesDir(), self:getName()) end

function Package:getSrcDir() return path.join(self.dir, "src") end

function Package:getTestDir() return path.join(self.dir, "tests") end

function Package:getConfigPath() return configPathAtDir(self.dir) end

function Package:getLockfilePath() return path.join(self.dir, "lde.lock") end

--- Records the feature flags enabled for this package, as resolved from the
--- dependency entry that pulled it in plus the platform's own flags. Set by the
--- installer; a package built outside an install (`lde compile` on itself) has
--- none recorded and falls back to the platform flags alone.
---@param flags string[]
function Package:setFeatures(flags) self.features = flags end

--- The feature flags enabled for this package, sorted.
---@return string[]
function Package:getFeatures()
	return require("lde-core.package.features").ofPackage(self)
end

---@param pkg lde.Package
---@param outputDir string
---@param captureLog lde.buildLog.Capture? # non-nil in compact mode: guest print + sh/cc output is captured (hidden) instead of streamed
---@param deps table<string, string>? # alias -> absolute output dir of each direct dependency
local function defaultBuildFn(pkg, outputDir, captureLog, deps)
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

	local luaPath, luaCPath = require("lde-core.package.run").getLuaPaths(pkg)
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
		const luajitPath = assert(require("lde-core.builder").get():getLuajitPath(toolchain.getTarget(), ccBin))
		return path.join(luajitPath, "lib", "liblde_stub.a")
	end
	-- The build script's state only passes on errors which are strings.
	local function ensureWasm()
		const ok, result = pcall(require("lde-core.global.wasmcc").ensure)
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

function Package:hasBuildScript()
	return self.buildfn ~= nil or fs.exists(self:getBuildScriptPath())
end

---@param outputDir string
---@param captureLog lde.buildLog.Capture? # non-nil in compact mode: build output is captured (hidden) and dumped to a temp file on failure
---@param deps table<string, string>? # alias -> absolute output dir of each direct dependency; nil reads LDE_DEPS (the __build-pkg worker)
---@return boolean? ok
---@return string? err
---@return lde.install.DeferredBuild? deferred # non-nil when the build spawned async native compiles
function Package:runBuildScript(outputDir, captureLog, deps)
	if deps == nil then
		local encoded = env.var("LDE_DEPS")
		if encoded ~= nil and encoded ~= "" then
			local ok, decoded = pcall(json.decode, encoded)
			if ok and type(decoded) == "table" then deps = decoded end
		end
	end
	return (self.buildfn or defaultBuildFn)(self, outputDir, captureLog, deps)
end

---@param dir string?
---@return lde.Package?, string?
function Package.openLDE(dir)
	local resolved, err = resolveDir(dir)
	if not resolved then return nil, err end
	local dir = resolved

	local configPath = configPathAtDir(dir)
	if not fs.exists(configPath) then
		return nil, "No lde.json found in directory: " .. dir
	end

	-- Parse and validate up front so a corrupt or nameless manifest fails
	-- cleanly at open instead of crashing later (getName, readConfig, ...).
	const stat = fs.stat(configPath)
	local content = fs.read(configPath)
	if not stat or not content then
		return nil, "Could not read lde.json: " .. configPath
	end

	local decoded, derr = safeJson.decodeJson(content)
	if not decoded then
		return nil, "Failed to parse " .. configPath .. ": " .. derr
	end
	normalizeDependencyAliases(decoded)
	if type(decoded.name) ~= "string" or decoded.name == "" then
		return nil, "Missing or invalid 'name' in " .. configPath
	end

	-- Dependency entries must be tables (or path shorthand strings); booleans
	-- and numbers crash downstream consumers (update, install) when indexed.
	for _, deps in ipairs({ decoded.dependencies, decoded.devDependencies }) do
		if deps ~= nil then
			if type(deps) ~= "table" then
				return nil, "Invalid 'dependencies' in " .. configPath
			end
			for alias, info in pairs(deps) do
				if type(info) ~= "table" and type(info) ~= "string" then
					return nil, "Invalid dependency '" .. tostring(alias) .. "' in " .. configPath
				end
			end
		end
	end

	return setmetatable({
		dir = dir,
		cachedConfig = Package.Config.new(decoded),
		cachedConfigMtime = stat.modifyTime,
	}, Package), nil
end

-- openRockspec + native-module helpers load the rockspec module lazily (it
-- pulls in `sea`/`rocked` at load, which a plain lde.json package never
-- needs) — see the lazyRequire assignments at the bottom of this file.

---@param dir string?
---@param rockspec string? # Path to rockspec, forwarded to openRockspec if no lde.json
---@return lde.Package?, string?
function Package.open(dir, rockspec)
	local resolved, err = resolveDir(dir)
	if not resolved then return nil, err end
	local dir = resolved

	if fs.exists(configPathAtDir(dir)) then
		return Package.openLDE(dir)
	end

	local pkg, perr = Package.openRockspec(dir, rockspec)
	if not pkg then
		-- A rockspec that exists but fails to open (bad syntax, unreadable)
		-- should report the real error instead of the generic "no package"
		-- message, which makes a typo'd rockspec look like a missing one.
		local hasRockspec = rockspec ~= nil
		if not hasRockspec and fs.isdir(dir) then
			const iter = fs.readdir(dir)
			if iter then
				for entry in iter do
					if entry.type == "file" and entry.name:match("%.rockspec$") then
						hasRockspec = true
						break
					end
				end
			end
		end
		if hasRockspec then
			return nil, perr
		end
		return nil, "No package found in directory: " .. dir
	end

	return pkg
end

---@return lde.Package.Config
function Package:readConfig()
	local configPath = self:getConfigPath()

	const s = fs.stat(configPath)
	if not s then
		errors.raise("Could not read lde.json: " .. configPath)
	end ---@cast s -nil

	if self.cachedConfig and self.cachedConfigMtime == s.modifyTime then
		return self.cachedConfig
	end

	local content = fs.read(configPath)
	if not content then
		errors.raise("Could not read lde.json: " .. configPath)
	end ---@cast content -nil

	local decoded, derr = safeJson.decodeJson(content)
	if not decoded then
		errors.raise("Failed to parse " .. configPath .. ": " .. derr)
	end ---@cast decoded -nil

	normalizeDependencyAliases(decoded)

	const newConfig = Package.Config.new(decoded)
	self.cachedConfig = newConfig
	self.cachedConfigMtime = s.modifyTime

	return newConfig
end

--- Reload the manifest from disk, bypassing the mtime cache.
---@return lde.Package.Config
function Package:reloadConfig()
	self.cachedConfig, self.cachedConfigMtime = nil, nil
	return self:readConfig()
end

---@return lde.Lockfile?
function Package:readLockfile()
	return Lockfile().open(self:getLockfilePath())
end

function Package:__tostring()
	return "Package(" .. self.dir .. ")"
end

--- Merges a lockfile entry onto its config entry: lock pins (commit, resolved
--- URLs) win, config-only fields (version for registry deps, optional, features)
--- fill the gaps. The lock entry can't replace the config entry wholesale — a
--- registry dep's version is only in lde.json, so makeNode would lose the
--- source type and fail to classify it.
---
--- The one exception is a commit spelled out in lde.json: that is the user's
--- explicit pin, so it outranks the commit a lockfile records. A lockfile left
--- behind by an older lde can pin a different commit (see
--- Package:updateDependencies and install/resolve.applyLock); without this the
--- manifest would be silently bypassed, since every consumer — install, update,
--- tree, outdated — reads dependencies through here.
---@param depInfo lde.Package.Config.Dependency
---@param lockedEntry lde.Lockfile.Dependency
local function mergeLockedEntry(depInfo, lockedEntry)
	---@type lde.Package.Config.Dependency
	local merged = {}
	for k, v in pairs(depInfo) do merged[k] = v end
	for k, v in pairs(lockedEntry) do
		if v ~= nil then merged[k] = v end
	end
	if depInfo.commit and merged.commit ~= depInfo.commit then
		merged.commit = depInfo.commit
	end
	return merged
end

--- Overlays lockfile pins onto a set of config dependency entries.
--- A lockfile whose pins don't match the manifest's current declarations must
--- not override them: the dep re-resolves from lde.json and the next install
--- rewrites the lockfile (see Lockfile:isStale). Without a usable lockfile the
--- manifest entries are returned as-is.
---@param self lde.Package
---@param deps table<string, lde.Package.Config.Dependency>
---@param config lde.Package.Config
---@return table<string, lde.Package.Config.Dependency>
local function mergedWithLockfile(self, deps, config)
	local lockfile = self:readLockfile()
	if not lockfile or lockfile:isStale(config) then return deps end

	-- Prefer locked versions (which have pinned commits) over lde.json, but
	-- preserve config-only flags (optional, features) that aren't stored in
	-- the lockfile.
	local merged = {}
	for name, depInfo in pairs(deps) do
		local lockedEntry = lockfile:getDependency(name)
		if lockedEntry then
			merged[name] = mergeLockedEntry(depInfo, lockedEntry)
		else
			merged[name] = depInfo
		end
	end
	return merged
end

function Package:getDependencies()
	const config = self:readConfig()
	return mergedWithLockfile(self, config.dependencies or {}, config)
end

function Package:getDevDependencies()
	const config = self:readConfig()
	return mergedWithLockfile(self, config.devDependencies or {}, config)
end

function Package:getName()
	return self:readConfig().name
end

---@param dir string
---@param info lde.Package.Config.Dependency
---@param relativeTo string?
function Package:getDependencyPath(dir, info, relativeTo)
	relativeTo = relativeTo or self.dir

	if info.git then
		if not info.commit then return nil, "no commit pinned for '" .. dir .. "'" end
		return gitCache.getGitRepoDir(dir, info.commit)
	elseif info.path then
		return path.normalize(path.join(relativeTo, info.path))
	elseif info.archive then
		return archiveCache.getOrInitArchive(info.archive)
	end
end

---@param opts { summary: boolean?, isLocked: boolean?, rootExtract: fun()? }?
function Package:installDevDependencies(opts)
	return self:installDependencies(self:getDevDependencies(), nil, nil, opts)
end

function Package:updateDevDependencies()
	return self:updateDependencies(self:getDevDependencies())
end

--- Quote a single argument for the shell that will run the script so it is
--- received verbatim: POSIX sh single quotes, cmd.exe double quotes.
---@param arg string
---@param isCmd boolean? # cmd.exe escaping instead of POSIX
local function shellQuote(arg, isCmd)
	if isCmd then
		return '"' .. arg:gsub('"', '""') .. '"'
	end
	return "'" .. arg:gsub("'", "'\\''") .. "'"
end

--- Quotes one argument for the shell `getScriptShell` returned (cmd.exe doubles
--- quotes; POSIX single-quotes).
---@param arg string
---@param isCmd boolean?
---@return string
function Package.quoteShellArg(arg, isCmd) return shellQuote(arg, isCmd) end

---@param name string # Name of a script defined in lde.json scripts table
---@param isCapture boolean? # If true, isCapture stdout/stderr instead of inheriting them
---@param args string[]? # Extra args appended to the script command (e.g. from `-- <args>`)
---@return boolean?
---@return string?
function Package:runScript(name, isCapture, args)
	const scripts = self:readConfig().scripts
	if not scripts or not scripts[name] then
		errors.raise("No script named '" .. name .. "' in lde.json")
	end ---@cast scripts -nil
	const opts = { cwd = self:getDir() }
	if not isCapture then
		opts.stdout = "inherit"
		opts.stderr = "inherit"
	end

	local cmd = scripts[name]
	local _, _, isCmd = toolchain.getScriptShell()
	if args and #args > 0 then
		local quoted = {}
		for i = 1, #args do
			quoted[i] = shellQuote(args[i], isCmd)
		end
		cmd = cmd .. " " .. table.concat(quoted, " ")
	end

	-- cmd.exe re-parses the line with its own quote rules, so pass it through
	-- verbatim instead of the MSVCRT-style per-arg escaping process applies on
	-- Windows; getShellExec also compensates for /c's quote stripping.
	const shellBin, shellArgs, isCmdShell = toolchain.getShellExec(cmd)
	if isCmdShell then opts.unsafe = true end

	const code, stdout, stderr = process.exec(shellBin, shellArgs, opts)
	if code == 0 then return true, stdout or stderr end
	-- process.exec returns empty strings (not nil) when the child wrote nothing;
	-- treat those as absent so a silent failure reports its exit code.
	if stdout and stdout ~= "" then return nil, stdout end
	if stderr and stderr ~= "" then return nil, stderr end
	return nil, "Script exited with " .. (code and ("exit code " .. tostring(code)) or "an unknown error")
end

-- Heavy commands load on first use: their module bodies pull in sea/rocked/luarocks/
-- lua-sys, which cost ~1ms on every invocation, including ones that never install.
-- The language server treats lazyRequire as `require` (runtime.special in .luarc.json),
-- so each member keeps its exact type. Both export shapes are supported:
-- `lazyRequire(m)` for a whole module, `lazyRequire(m).member` for one member.
---@param moduleName string
---@return any # statically the module's return type (runtime.special)
local function lazyRequire(moduleName)
	local real ---@type any
	return setmetatable({}, {
		__call = function(_, ...)
			if real == nil then real = require(moduleName) end
			if type(real) == "function" then return real(...) end
			return real
		end,
		__index = function(_, key)
			return function(...)
				if real == nil then real = require(moduleName) end
				return real[key](...)
			end
		end,
	})
end

Package.init                = lazyRequire("lde-core.package.initialize")
Package.build               = lazyRequire("lde-core.package.build").build
Package.installDependencies = lazyRequire("lde-core.package.install")
Package.updateDependencies  = lazyRequire("lde-core.package.update")
Package.bundle              = lazyRequire("lde-core.package.bundle")
Package.compile             = lazyRequire("lde-core.package.compile")
Package.bloat               = lazyRequire("lde-core.package.bloat")
Package.runFile             = lazyRequire("lde-core.package.run").runFile
Package.runFilePrepared     = lazyRequire("lde-core.package.run").runFilePrepared
Package.runString           = lazyRequire("lde-core.package.run").runString
Package.createState         = lazyRequire("lde-core.package.run").createState
Package.runTests            = lazyRequire("lde-core.package.test")
Package.openRockspec        = lazyRequire("lde-core.package.rockspec").open
Package.nativeGccArgs       = lazyRequire("lde-core.package.rockspec").nativeGccArgs
Package.normalizeNativeModule = lazyRequire("lde-core.package.rockspec").normalizeNativeModule
Package.resolveExternalDeps = lazyRequire("lde-core.package.rockspec").resolveExternalDeps

return Package

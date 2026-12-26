const progress = require("lde-core.progress")
const fs = require("fs")
const path = require("path")
const json = require("json")
const process = require("process")
local env = require("env")
const toolchain = require("lde-core.global.toolchain")
const errors = require("lde-core.error")
const verbosity = require("lde-core.verbosity")
const teal = require("lde-core.teal")
const asyncBuild = require("lde-core.util.async-build")
const buildLog = require("lde-core.util.build-log")
const childPool = require("lde-core.util.childpool")
const stamp = require("lde-core.util.stamp")
const util = require("util")
const featureFlags = require("lde-core.package.features")

---@type table<lde.Package, boolean>
const currentlyBuilding = setmetatable({}, { __mode = "k" })
const lock = require("dirlock")

--- Whether the link at `dest` already leads to `src`; nil where the platform cannot say cheaply.
--- An up-to-date link is left alone: replacing it is a moment where `dest` may be missing, and on
--- Windows, where a junction cannot be renamed over another, that moment is a delete and a create.
---@type (fun(dest: string, src: string): boolean)?
local linksTo
if jit.os ~= "Windows" then
	local ffi = require("ffi")
	local declared = pcall(ffi.cdef, [[long readlink(const char *path, char *buf, size_t bufsiz);]])
	if declared and pcall(function() return ffi.C.readlink end) then
		local Buffer = ffi.typeof("char[?]")
		local buffer = Buffer(4096)
		linksTo = function(dest, src)
			local length = ffi.C.readlink(dest, buffer, 4096)
			if length == nil or length < 0 then return false end
			return ffi.string(buffer, tonumber(length)) == src
		end
	end
else
	local ffi = require("ffi")
	-- A junction has no text target to read back; where it leads is the path Windows resolves
	-- when it is opened, and the same call names the source directory, so the two compare.
	local declared = pcall(ffi.cdef, [[
		int lde_build_MultiByteToWideChar(unsigned int cp, unsigned long flags, const char *str, int len, uint16_t *wide, int wideLen) __asm__("MultiByteToWideChar");
		void *lde_build_CreateFileW(const uint16_t *name, unsigned long access, unsigned long share, void *security, unsigned long disposition, unsigned long flags, void *template) __asm__("CreateFileW");
		unsigned long lde_build_GetFinalPathNameByHandleW(void *file, uint16_t *path, unsigned long size, unsigned long flags) __asm__("GetFinalPathNameByHandleW");
		int lde_build_CloseHandle(void *handle) __asm__("CloseHandle");
	]])
	if declared then
		const WIDE = 32768
		const wide = ffi.new("uint16_t[?]", WIDE)
		const final = ffi.new("uint16_t[?]", WIDE)
		const CP_UTF8, SHARE_ALL, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS = 65001, 7, 3, 0x02000000
		--- The resolved path a directory opens as, as UTF-16 code units in a string; nil when it
		--- does not exist.
		---@param p string
		---@return string?
		local function finalPath(p)
			local units = ffi.C.lde_build_MultiByteToWideChar(CP_UTF8, 0, p, #p, wide, WIDE - 1)
			if units <= 0 then return nil end
			wide[units] = 0
			local handle = ffi.C.lde_build_CreateFileW(wide, 0, SHARE_ALL, nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nil)
			if ffi.cast("intptr_t", handle) == -1 then return nil end
			local length = ffi.C.lde_build_GetFinalPathNameByHandleW(handle, final, WIDE, 0)
			ffi.C.lde_build_CloseHandle(handle)
			if length == 0 or length >= WIDE then return nil end
			return ffi.string(final, length * 2)
		end
		linksTo = function(dest, src)
			local leads = finalPath(dest)
			return leads ~= nil and leads == finalPath(src)
		end
	end
end
---@type table<string, boolean>
const alreadyBuilt = {}

-- Stamp of every build input (size/mtime/rapidhash of src/, lde.json, build.lua) letting the build script be skipped when none changed; the compile target is part of the stamp, so switching --target rebuilds.
const STAMP_FILE = ".lde-build-stamp"
local STAMP_VERSION = 2 -- ldesym1: dev modules link liblde_stub.a

-- Bumped whenever a build.lua run by the `__build-pkg` worker must behave differently, so a
-- parent never hands a build to an older binary's worker (see workerSpeaksProtocol).
local WORKER_PROTOCOL = "2"

---@type table<string, boolean>
const workerProtocolOk = {}

--- Whether `ldeBin`'s `__build-pkg` worker runs build scripts the way this lde-core does. The
--- worker executes the binary's own lde-core/lde-build, which is older than this code when a
--- nightly runs lde from source (`lde run -- compile`): such a worker would build dev modules
--- without the stub and without build:dependency, and the stamp written here would then vouch
--- for that output. Probed once per binary.
---@param ldeBin string
local function workerSpeaksProtocol(ldeBin)
	local known = workerProtocolOk[ldeBin]
	if known == nil then
		const code, stdout = process.exec(ldeBin, { "__build-protocol" }, { stdout = "pipe", stderr = "pipe" })
		known = code == 0 and (stdout or ""):match("^%s*(%S+)") == WORKER_PROTOCOL
		workerProtocolOk[ldeBin] = known
	end
	return known
end

---@param package lde.Package
---@return table<string, string> relative path -> absolute path
local function collectInputFiles(package)
	const inputs = {}
	local srcDir = package:getSrcDir()
	if fs.isdir(srcDir) then
		-- The stamp check walks src/ on every build and dependency-integrity check; a
		-- direct readdir walk skips the glob match and path.relative cost of fs.scan.
		local stack = { { dir = srcDir, rel = "" } }
		while #stack > 0 do
			local frame = assert(stack[#stack])
			stack[#stack] = nil
			local iter = fs.readdir(frame.dir)
			if iter then
				for entry in iter do
					local entryPath = path.join(frame.dir, entry.name)
					local entryType = entry.type
					if entryType == "unknown" then
						local s = fs.lstat(entryPath)
						entryType = s and s.type or "unknown"
					end
					if entryType == "dir" then
						stack[#stack + 1] = { dir = entryPath, rel = frame.rel .. entry.name .. "/" }
					elseif entryType == "file" then
						inputs["src/" .. frame.rel .. entry.name] = entryPath
					end
				end
			end
		end
	end
	inputs[path.basename(package:getConfigPath())] = package:getConfigPath()
	inputs["build.lua"] = package:getBuildScriptPath()
	return inputs
end

--- What a build depends on besides its files: the compile target, and the environment variables its
--- script names. `os.getenv("X")` in a build script is an input like any other, and a build kept from
--- when X was something else is a build of something else. Their values are hashed, not kept: one can
--- be a secret.
---@param package lde.Package
---@return string
local function stampKey(package)
	const target = toolchain.getTargetKey()
	const source = fs.read(package:getBuildScriptPath())
	if not source then return target end

	---@type table<string, boolean>, string[]
	const seen, names = {}, {}
	for name in source:gmatch("getenv%s*%(?%s*[\"']([%w_]+)[\"']") do
		-- lde sets these itself for the script it runs, to the directory being built.
		if not seen[name] and name ~= "LDE_OUTPUT_DIR" and name ~= "LPM_OUTPUT_DIR" then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	if #names == 0 then return target end

	table.sort(names)
	const values = {}
	for i, name in ipairs(names) do
		const value = os.getenv(name)
		values[i] = name .. (value and "=" .. value or "")
	end
	return target .. " env:" .. util.hash(table.concat(values, "\0"))
end

--- A stored stamp for a different compile target is always stale.
---@param package lde.Package
---@param stampPath string
---@return boolean hasChanged
---@return table<string, lde.StampFile> current
local function checkInputs(package, stampPath)
	const stored, storedTarget = stamp.read(stampPath, STAMP_VERSION)
	const changed, current = stamp.check(collectInputFiles(package), stored)
	return storedTarget ~= stampKey(package) or changed, current
end

--- Points `dest` at `src` with no moment where `dest` is missing. Every `lde run` relinks the
--- package, and another process (a test file running in parallel, a server) may be requiring a
--- module through the link at that instant: deleting and recreating it made those requires fail.
--- The new link is made beside the old one and renamed over it, which POSIX does atomically;
--- where rename cannot replace the link (a Windows junction), it is deleted and made again.
---@param src string
---@param dest string
local function relink(src, dest)
	if not fs.islink(dest) then
		fs.mklink(src, dest)
		return
	end
	-- The build lock on `dest` is held here, so one staging name per destination is enough.
	const staged = dest .. ".lde-link"
	if fs.islink(staged) then fs.delete(staged) end
	if fs.mklink(src, staged) and fs.move(staged, dest) then return end
	if fs.islink(staged) then fs.delete(staged) end
	fs.delete(dest)
	fs.mklink(src, dest)
end

--- Empties a build output dir before a rebuild. Windows refuses to delete a DLL the running
--- process has loaded (`lde run -- compile` rebuilding lde's own deps), but it does allow
--- renaming it, so whatever survives the delete is renamed out of the way with a suffix no
--- native-extension scan matches; the next rebuild deletes those once nothing holds them.
---@param dir string
local function clearOutputDir(dir)
	fs.rmdir(dir)
	if not fs.isdir(dir) then return end
	for rel in fs.scan(dir, "**") do
		const file = path.join(dir, rel)
		if not fs.isdir(file) and not rel:match("%.lde%-old$") then
			const aside = file .. ".lde-old"
			if fs.exists(aside) then fs.delete(aside) end
			fs.move(file, fs.exists(aside) and (aside .. "-" .. tostring(os.time())) or aside)
		end
	end
end

--- The direct dependencies a build script may read, as alias -> absolute output
--- dir. Destinations come from the scheduler's depDest, so build:dependency()
--- names exactly the directory the scheduler built. Optional deps disabled by
--- the package's feature flags are left out so build:dependency() raises for
--- them. Dev deps are included for the root package, whose install creates them;
--- a dependency's own dev deps are never installed, so they only appear when
--- something at that path exists.
---@param package lde.Package
---@param dest string # the package's own build output dir
local function dependencyDirs(package, dest)
	const modulesDir = path.dirname(dest)
	const depDest = require("lde-core.package.install.scheduler").depDest
	const enabled = featureFlags.enabledDependencies(featureFlags.of(package), package:getFeatures())

	---@type table<string, string>
	const dirs = {}
	for alias, info in pairs(package:getDependencies()) do
		if not info.optional or enabled[alias] then dirs[alias] = depDest(modulesDir, alias) end
	end
	for alias, info in pairs(package:getDevDependencies()) do
		const dir = depDest(modulesDir, alias)
		if (not info.optional or enabled[alias]) and fs.exists(dir) then dirs[alias] = dir end
	end
	return dirs
end

---@param package lde.Package
---@param destinationPath string?
---@param opts { async: boolean? }? # async: return the deferred native builder (install scheduler only)
---@return boolean hasBuilt # true when a build script actually ran (and finished)
---@return lde.install.DeferredBuild? deferred # finalizer for async native builds (rockspec builtin or a build.lua subprocess)
local function buildPackage(package, destinationPath, opts)
	if currentlyBuilding[package] then return false end
	currentlyBuilding[package] = true

	-- A concurrent cache retirement can remove the source tree between opening the
	-- package and building it. Creating the build lock then recreates an empty
	-- directory under the tar cache, which later resolutions would trust as a
	-- valid cache entry (and fail with "No rockspec found in src rock").
	if not fs.isdir(package:getDir()) then
		currentlyBuilding[package] = nil
		errors.raise("Package source directory disappeared while building '"
			.. package:getName() .. "' (concurrent cache cleanup)")
	end

	-- A plain package is only a link to src/. An already-correct link needs neither the lock nor
	-- a relink (on Windows a relink is a delete and a create, a moment the package is missing to
	-- every process requiring it), and a stale link is fixed without serializing against other
	-- plain-package runs.
	if linksTo ~= nil and destinationPath == nil and opts == nil
		and package.buildfn == nil and not fs.exists(package:getBuildScriptPath())
		and not teal:hasSource(package:getSrcDir()) then
		const srcDir = package:getSrcDir()
		const dest = path.join(package:getModulesDir(), package:getName())
		if not (fs.islink(dest) and linksTo(dest, srcDir)) then
			const target = path.dirname(dest)
			if not fs.isdir(target) then fs.mkdir(target) end
			if not fs.islink(dest) and fs.isdir(dest) then fs.rmdir(dest) end
			relink(srcDir, dest)
		end
		currentlyBuilding[package] = nil
		return false, nil
	end

	-- The re-entrancy guard must be cleared even on failure: a leaked guard makes every later build silently no-op (pcall reports the returned false as success).
	-- Serialize builds of the same destination across processes: a cached rock is
	-- built in place under ~/.lde/tar, so a second install (or a second test
	-- shard resolving the same compiler) would otherwise delete the directory the
	-- first is linking into.
	const buildLock = lock.acquire(destinationPath or path.join(package:getModulesDir(), package:getName()))

	local ok, hasBuilt, deferred = xpcall(function()
		-- A parameter with a declared type is not narrowed by assigning to it, so the default must go through a local.
		const dest = destinationPath or path.join(package:getModulesDir(), package:getName())

		local target = path.dirname(dest)
		if not fs.isdir(target) then fs.mkdir(target) end

		---@type lde.install.DeferredBuild?
		local deferred = nil
		-- Rockspec packages have no build.lua, so checkInputs never runs and their buildfn gates on its own .lde-built stamp instead.
		local inputsChanged = true
		local hasBuilt = false

		if package:hasBuildScript() then
		-- Remove a symlink left by a previous no-build-script run before the build script writes into destinationPath as a dir.
		if fs.islink(dest) then fs.delete(dest) end

		local stampPath = path.join(dest, STAMP_FILE)
		local current = nil
		if fs.exists(package:getBuildScriptPath()) then
			inputsChanged, current = checkInputs(package, stampPath)
		end

		if inputsChanged then
			-- build.lua packages are stamped here, so a rebuild starts clean. A
			-- rockspec buildfn is stamped by its own .lde-built check and cleans
			-- its output dir only when it actually rebuilds: deleting it here made
			-- every concurrent build wipe a tree another process was loading, which
			-- surfaced as "invalid ELF header" or a vanished native module.
			if package.buildfn == nil and fs.isdir(dest) then clearOutputDir(dest) end

			-- Key by target too: a cross compile after a native build in the same process must not skip the rebuild.
			const buildKey = dest .. "\n" .. toolchain.getTargetKey()
			const alreadyDone = alreadyBuilt[buildKey] or fs.exists(path.join(dest, ".lde-built"))
			-- Installing shows its own line for each package.
			const activity = not opts?.async and not alreadyDone and progress.start(package:getName(), { info = "building" }) or nil
			-- Compact mode: build.lua output is hidden by default and only dumped to a temp file if the build fails (see util/build-log).
			const capture = (not verbosity.isVerbose) ? buildLog.newCapture() : nil

			-- Stamped after a successful build (or a confirmed no-change run) so the next build can skip; the subprocess path does this in its finalizer after the child exits.
			const writeStamp = function()
				if current then
					fs.write(stampPath, json.encode({
						version = STAMP_VERSION,
						target = stampKey(package),
						files = current,
					}))
				end
			end

			-- A build.lua runs synchronously through os.execute and blocks the host LuaJIT; during the install build pass run it in a subprocess so independent native builds overlap (rockspec buildfn keeps its own async-gcc path).
			const buildDeps = dependencyDirs(package, dest)
			const ldeBin = os.getenv("LDE_BIN") or env.execPath()
			if asyncBuild.isActive() and package.buildfn == nil and fs.exists(package:getBuildScriptPath())
				and ldeBin and workerSpeaksProtocol(ldeBin) then

				-- CreateProcess (Windows) fails when the cwd doesn't exist, and this is usually the first build: create the output dir up front so the spawn succeeds everywhere.
				if not fs.isdir(dest) then fs.mkdir(dest) end
				const buildTarget = toolchain.getTarget()
				const targetName = buildTarget?.name ?? ""

				-- The worker captures (compact) or streams (verbose, via LDE_VERBOSE) its own output; stdout stays "inherit" since it prints nothing unless verbose, so there is no pipe to deadlock on.
				const child, serr = process.spawn(ldeBin,
					{ "__build-pkg", package:getDir(), dest, targetName },
					-- cwd = dest so the worker's build:sh os.execute calls resolve relative paths against the output dir.
					-- LDE_FEATURES carries the flags the resolver recorded for this dependency:
					-- the worker opens the package fresh, so it cannot see the in-process instance's setFeatures().
					{
						stdout = "inherit",
						stderr = "inherit",
						cwd = dest,
						env = {
							LDE_VERBOSE = verbosity.isVerbose ? "1" : nil,
							LDE_FEATURES = json.encode(package:getFeatures()),
							-- Same map the in-process path hands over: the worker reopens the
							-- package and builds it fresh, so it cannot see this instance.
							LDE_DEPS = json.encode(buildDeps),
						},
					})
				if not child then ---@cast child -nil
				end
				if not child then
					if activity then activity:finish() end
					errors.raise("Failed to spawn build worker for '" .. package:getName() .. "': " .. (serr or "spawn failed"))
				end
				hasBuilt = true
				alreadyBuilt[buildKey] = true
				-- child:poll() reaps the process on POSIX, so the exit code must be captured there (a later wait() returns ECHILD with an uninitialized status).
				local exitCode
				deferred = {
					poll = function()
						local code = child:poll()
						if code == nil then return nil end
						exitCode = code
						return true
					end,
					finalize = function()
						local code = exitCode or child:wait()
						if code ~= 0 then
							-- The worker wrote the captured output to the deterministic log path before exiting; read it back so the failure prints the full output.
							local msg = "build worker exited with code " .. tostring(code)
							local logPath = buildLog.pathFor(dest)
							if fs.exists(logPath) then
								local content = fs.read(logPath)
								msg ..= "\n  Full build output at " .. logPath
								if content and content ~= "" then msg ..= "\n\n" .. content end
							end
							return nil, msg
						end
						writeStamp()
						if activity then activity:finish("Built " .. package:getName()) end
						return true
					end,
				}
			else
				local ok, err, asyncFinalizer = package:runBuildScript(dest, capture, buildDeps)
				if not ok and not asyncFinalizer then
					if activity then activity:finish() end
					local msg = "Build script failed for package '" .. package:getName() .. "': " .. errors.message(err)
					local logPath = capture ? (capture:write(dest)) : nil
					if logPath then msg ..= "\n  Full build output at " .. logPath end
					local content = capture ? table.concat(capture.parts) : nil
					if content and content ~= "" then msg ..= "\n\n" .. content end
					errors.raise(msg)
				end
				if activity and not asyncFinalizer then activity:finish("Built " .. package:getName()) end
				deferred = asyncFinalizer
				hasBuilt = true
				alreadyBuilt[buildKey] = true
				if not asyncFinalizer then writeStamp() end
			end
		end
	else
		const srcDir = package:getSrcDir()
		const isTeal = teal:hasSource(srcDir)
		if fs.islink(dest) then
			-- A plain package is relinked in place below; only compiled output needs the link gone first.
			if isTeal then fs.delete(dest) end
		elseif fs.isdir(dest) then
			fs.rmdir(dest)
		end
		if isTeal then
			-- Teal: compile .tl sources to .lua (instead of symlinking) so the rest of the pipeline only sees Lua.
			teal:compileDir(srcDir, dest)
		else
			relink(srcDir, dest)
		end
	end

		return hasBuilt, deferred
	end, e -> e)

	currentlyBuilding[package] = nil
	if not ok then
		lock.release(buildLock)
		error(hasBuilt, 0)
	end
	if deferred then
		-- Deferred native compiles still write into the destination: hold the lock
		-- until the caller finalizes them.
		const finalize = deferred.finalize
		deferred.finalize = function()
			const finalized, ferr = finalize()
			lock.release(buildLock)
			return finalized, ferr
		end
		-- Only the install scheduler overlaps builds; every other caller reads the
		-- tree right after, so it must wait for the linker instead of racing it.
		if opts?.async then return hasBuilt, deferred end
		while deferred.poll() == nil do
			childPool.sleep(20)
			progress.tick()
		end
		local built, buildErr = deferred.finalize()
		if not built then
			errors.raise("Build failed for '" .. package:getName() .. "': " .. tostring(buildErr))
		end
		return hasBuilt, nil
	end
	lock.release(buildLock)
	return hasBuilt, nil
end

--- Used by the install fast path so `lde sync`/`lde run` rebuild a path dep whose source changed even when the root .installed marker still matches (a missing stamp counts as stale).
---@param package lde.Package
---@param dest string
local function isStale(package, dest)
	local stampPath = path.join(dest, STAMP_FILE)
	local hasChanged, _ = checkInputs(package, stampPath)
	return hasChanged
end

---@class lde.packageBuild
---@field build fun(package: lde.Package, destinationPath: string?, opts: { async: boolean? }?): boolean?, lde.install.DeferredBuild?
---@field isStale fun(package: lde.Package, destinationPath: string): boolean
---@field WORKER_PROTOCOL string # what `lde __build-protocol` prints; see workerSpeaksProtocol

---@type lde.packageBuild
return { build = buildPackage, isStale = isStale, WORKER_PROTOCOL = WORKER_PROTOCOL }

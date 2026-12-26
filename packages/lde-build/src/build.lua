const curl = require("curl-sys")
const fs = require("fs")
const path = require("path")
const archive = require("archive")
const process = require("process")

-- Minimal lua-sys surface; the full classes live in the lua-sys package dependency.
---@class lua.State
---@field load fun(self: lua.State, code: string, name?: string): lua.Chunk
---@class lua.Chunk
---@field call fun(self: lua.Chunk, ...: any): any

--- Created by lde-core's build-log; lde-build only appends to it.
---@class lde.buildLog.Capture
---@field append fun(self: lde.buildLog.Capture, ...: string?)

---@class lde.build.Instance
---@field outDir string
---@field cacheDir string # Relative path at output dir to a directory kept across rebuilds and never bundled: `../.lde-cache/<package>`
---@field gccBin string
---@field target string # clang triple for the current build (target triple when cross-compiling, host triple otherwise)
---@field targetFlag string? # clang -target flag when cross-compiling, nil when native
---@field captureLog lde.buildLog.Capture? # non-nil: capture build:sh/build:cc output instead of streaming it
---@field features table<string, boolean> # enabled feature flags, keyed by flag name
---@field stubLib (string|fun():string)? # LuaJIT fork's liblde_stub.a; resolved lazily on the first shared link
---@field ensureWasm (fun(): string)? # non-nil: the target is WebAssembly; installs its compiler and returns the linker
const Instance = {}
Instance.__index = Instance

---@param outDir string
---@param gccBin? string # compiler binary; defaults to "gcc"
---@param target? string # triple reported by build:target()/build.target
---@param targetFlag? string # clang -target flag to prepend to every cc invocation
---@param captureLog lde.buildLog.Capture? # non-nil in compact mode: build output is captured (hidden) and dumped to a temp file on failure
---@param stubLib (string|fun():string)? # liblde_stub.a of the LuaJIT dist for the build target
function Instance.new(outDir, gccBin, target, targetFlag, captureLog, stubLib)
	return setmetatable({
		outDir = outDir,
		-- Beside the output dir rather than in it: a rebuild clears the output dir, and what a build
		-- caches (downloads, a library per target) outlives it. A dot entry of target/, so no bundle,
		-- compile or require ever sees it.
		cacheDir = "../.lde-cache/" .. path.basename(outDir),
		gccBin = gccBin or "gcc",
		target = target or "unknown",
		targetFlag = targetFlag,
		captureLog = captureLog,
		stubLib = stubLib,
		features = {},
	}, Instance)
end

---@param flags string[]
---@return lde.build.Instance self
function Instance:setFeatures(flags)
	const set = {}
	for _, flag in ipairs(flags) do
		set[flag] = true
	end
	self.features = set
	return self
end

--- The build script sees the same answer as the `features` exclusions the bundler applies.
---@param name string
---@return boolean
function Instance:feature(name)
	return self.features[name] == true
end

---@param url string
function Instance:fetch(url)
	-- Total-time budget: a server that never finishes the body would hang the build.
	local res, err = curl.get(url, { url = url, timeout = 120 })
	if not res then
		error("failed to fetch " .. url .. ": " .. err)
	end

	return res.body
end

---@param rel string # Relative path at output dir
---@param content string
function Instance:write(rel, content)
	local full = path.join(self.outDir, rel)
	fs.mkdirAll(path.dirname(full))
	assert(fs.write(full, content), "failed to write " .. full)
end

---@param rel string # Relative path at output dir
---@return string
function Instance:read(rel)
	local full = path.join(self.outDir, rel)
	local res = fs.read(full)
	assert(res, "failed to read " .. full)
	return res
end

---@param rel string # Relative path at output dir
---@param dest string # Relative path at output dir
function Instance:extract(rel, dest)
	local full = path.join(self.outDir, rel)

	local ok, err = archive.new(full):extract(path.join(self.outDir, dest))
	if not ok then
		error("failed to extract " .. full .. ": " .. (err or "unknown error"))
	end
end

---@param rel string # Relative path at output dir
---@param dest string # Relative path at output dir
function Instance:copy(rel, dest)
	local full = path.join(self.outDir, rel)
	const destAbs = path.join(self.outDir, dest)
	fs.mkdirAll(path.dirname(destAbs)) -- As for the cache directory, which nothing makes before it is used.

	-- Native outputs can be dlopen'd while a rebuild replaces them; copy atomically.
	local ok, err
	if fs.isfile(full) then
		ok = fs.copyAtomic(full, destAbs)
	else
		ok, err = fs.copy(full, destAbs)
	end

	if not ok then
		error("failed to copy " .. full .. ": " .. (err or "copy failed"))
	end
end

---@param rel string # Relative path at output dir
function Instance:delete(rel)
	local full = path.join(self.outDir, rel)

	local ok, err = fs.delete(full)
	if not ok then
		error("failed to remove " .. full .. ": " .. (err or "unknown error"))
	end
end

---@param rel string # Relative path at output dir
---@param dest string # Relative path at output dir
function Instance:move(rel, dest)
	local full = path.join(self.outDir, rel)

	const destAbs = path.join(self.outDir, dest)
	fs.mkdirAll(path.dirname(destAbs))
	local ok, err = fs.move(full, destAbs)
	if not ok then
		error("failed to move " .. full .. ": " .. (err or "unknown error"))
	end
end

---@param rel string # Relative path at output dir
function Instance:exists(rel)
	local full = path.join(self.outDir, rel)
	return fs.exists(full)
end

--- `*`/`?` stop at a separator, `**` crosses it, and a leading "**/" also matches the scanned dir.
---@param rel string # Relative path at output dir
---@param glob? string # Glob filter, matched against paths relative to rel
---@return string[] # matching paths relative to the output dir, unsorted
function Instance:scan(rel, glob)
	const root = path.normalize(rel)
	local full = path.join(self.outDir, root)
	if not fs.isdir(full) then
		return {}
	end

	-- fs.scan globs absolute paths with the platform separator (unusable on Windows),
	-- so filter here; a leading "**/" needs a second pattern.
	local pattern, rootPattern
	if glob then
		pattern = fs.globToPattern(glob)
		if glob:sub(1, 3) == "**/" then
			rootPattern = fs.globToPattern(glob:sub(4))
		end
	end

	-- fs.scan returns paths relative to the scanned dir; re-rooting on the output dir is a prefix.
	local prefix = root == "." and "" or root .. path.separator
	local files = {}

	for child in fs.scan(full, "**") do
		const normalized = child:gsub("\\", "/")
		const isMatch = not pattern or normalized:find(pattern) ~= nil
			or (rootPattern ~= nil and normalized:find(rootPattern) ~= nil)

		if isMatch then
			files[#files + 1] = prefix .. child
		end
	end

	return files
end

---@param cmd string
function Instance:sh(cmd)
	-- Run in the output dir so `build:sh(...)` writes where the rest of the API does.
	-- Compact mode captures output, verbose streams it; both pipes are drained so >64KB
	-- can't deadlock. Pass the command verbatim (`unsafe`, a no-op on POSIX).
	local shell, flag = jit.os == "Windows" ? "cmd" : "sh", jit.os == "Windows" ? "/c" : "-c"
	if self.captureLog then
		local code, stdout, stderr = process.exec(shell, { flag, cmd }, {
			cwd = self.outDir,
			unsafe = true,
			stdout = "pipe",
			stderr = "pipe",
		})
		self.captureLog:append("$ " .. cmd .. "\n", stdout, stderr)
		assert(code == 0, "failed to execute " .. cmd)
		return
	end

	local child, serr = process.spawn(shell, { flag, cmd }, {
		cwd = self.outDir,
		unsafe = true,
		stdout = "inherit",
		stderr = "inherit",
	})
	assert(child, "failed to execute " .. cmd .. ": " .. (serr or "unknown error")) ---@cast child -nil
	local code = child:wait()
	assert(code == 0, "failed to execute " .. cmd)
end

--- Flags that take the following token as their value, so a bare value is not
--- mistaken for a source file or dropped.
local CC_VALUE_FLAGS = {
	["-I"] = true, ["-D"] = true, ["-U"] = true, ["-isystem"] = true,
	["-include"] = true, ["-iquote"] = true, ["-x"] = true, ["-target"] = true,
	-- Darwin/iOS and cross flags: a separate value token must travel with its
	-- flag into the static object rebuild, not be mistaken for a source file.
	["-isysroot"] = true, ["--sysroot"] = true, ["-arch"] = true, ["-iframework"] = true,
	["-F"] = true, ["-idirafter"] = true,
}

--- After a successful shared-library link, record the objects the link used
--- (compiling each source once more to an object, copying object inputs, and
--- listing archives) so `lde compile` links the module into the executable
--- instead of embedding the shared library. This is the only place a build
--- script's flags are known, so objects for source inputs are built here.
---@param execArgs string[] # the exact compiler arguments the link used
---@param execEnv table<string, string>?
local function writeStaticObjects(self, execArgs, execEnv)
	---@type string?, boolean
	local outPath, isShared = nil, false
	---@type string[]
	local sources, compile, libs, inputs, archives = {}, {}, {}, {}, {}
	local i = 1
	while i <= #execArgs do
		const a = execArgs[i]
		if a == "-o" then
			outPath = execArgs[i + 1]
			i = i + 2
		elseif a == "-shared" or a == "-dynamiclib" then
			isShared = true
			i = i + 1
		elseif a == "-c" then
			-- Already an object build: nothing links, nothing to record.
			return
		elseif a == "-undefined" or a == "-install_name" then
			i = i + 2
		elseif a == "-framework" or a == "-weak_framework" then
			-- The final link gets one argv token: sea passes each lib verbatim, and
			-- `-Wl,-framework,X` survives both argv and response-file splitting.
			const name = execArgs[i + 1]
			if name then
				libs[#libs + 1] = "-Wl," .. a .. "," .. name
				i = i + 2
			else
				i = i + 1
			end
		elseif a:match("^%-Wl,%-framework,") or a:match("^%-Wl,%-weak_framework,") then
			libs[#libs + 1] = a
			i = i + 1
		elseif a:match("^%-Wl,") then
			i = i + 1
		elseif a:match("^%-l") or a:match("^%-L") then
			libs[#libs + 1] = a
			i = i + 1
		elseif CC_VALUE_FLAGS[a] then
			compile[#compile + 1] = a
			compile[#compile + 1] = execArgs[i + 1]
			i = i + 2
		elseif a:match("%.[cC]$") or a:match("%.cc$") or a:match("%.cpp$") or a:match("%.cxx$")
			or a:match("%.S$") or a:match("%.m$") or a:match("%.mm$") then
			sources[#sources + 1] = a
			i = i + 1
		elseif a:match("%.[oO]$") or a:match("%.[oO][bB][jJ]$") then
			inputs[#inputs + 1] = a
			i = i + 1
		elseif a:match("%.[aA]$") or a:match("%.[lL][iI][bB]$") then
			archives[#archives + 1] = a
			i = i + 1
		elseif a:sub(1, 1) == "-" then
			compile[#compile + 1] = a
			i = i + 1
		else
			i = i + 1
		end
	end

	if not isShared or not outPath or (#sources == 0 and #inputs == 0 and #archives == 0) then return end
	const outAbs = path.isAbsolute(outPath) and outPath or path.join(self.outDir, outPath)
	const artifactDir = path.dirname(outAbs)
	const artifact = path.basename(outAbs)
	const artifactKey = artifact:gsub("[^%w]", "_")
	const staticDir = path.join(artifactDir, ".lde-static")
	const objDir = path.join(staticDir, "obj", artifactKey)
	if not fs.isdir(objDir) then fs.mkdirAll(objDir) end

	---@param used table<string, boolean>
	---@param base string
	---@return string
	local function uniqueName(used, base)
		local name = base
		local n = 2
		while used[name] do
			name = n .. "-" .. base
			n = n + 1
		end
		used[name] = true
		return name
	end

	---@type table<string, boolean>, table<string, boolean>
	local usedObjects, usedLibs = {}, {}
	local objects = {}
	for _, source in ipairs(sources) do
		-- Two folders may have a file of the same name.
		const object = path.join(objDir, uniqueName(usedObjects, (path.basename(source):gsub("%.[%w]+$", ".o"))))
		objects[#objects + 1] = object
		const cargs = {}
		for _, flag in ipairs(compile) do cargs[#cargs + 1] = flag end
		cargs[#cargs + 1] = "-c"
		cargs[#cargs + 1] = source
		cargs[#cargs + 1] = "-o"
		cargs[#cargs + 1] = object
		const code, stdout, stderr = process.exec(self.gccBin, cargs, { cwd = self.outDir, env = execEnv })
		-- best effort: the compile reports the embed fallback
		if code ~= 0 then return nil, (stderr or "") .. (stdout or "") end
	end

	-- Build scripts delete their objects after linking, so keep a copy here.
	for _, input in ipairs(inputs) do
		const inputAbs = path.isAbsolute(input) and path.normalize(input)
			or path.normalize(path.join(self.outDir, input))
		const object = path.join(objDir, uniqueName(usedObjects, path.basename(inputAbs)))
		if inputAbs ~= object and not fs.copy(inputAbs, object) then return end
		objects[#objects + 1] = object
	end

	const outRoot = path.normalize(self.outDir)
	---@param abs string
	---@return boolean
	local function isInsideOutDir(abs)
		if outRoot == "." then
			return not path.isAbsolute(abs) and abs ~= ".." and abs:sub(1, 3) ~= ".." .. path.separator
		end
		const prefix = outRoot:sub(-1) == path.separator and outRoot or outRoot .. path.separator
		return abs == outRoot or abs:sub(1, #prefix) == prefix
	end

	const libDir = path.join(staticDir, "lib", artifactKey)
	for _, archiveArg in ipairs(archives) do
		const libAbs = path.isAbsolute(archiveArg) and path.normalize(archiveArg)
			or path.normalize(path.join(self.outDir, archiveArg))
		local entry = libAbs
		-- An archive the build left in the output dir is copied beside the sidecar
		-- like an object input; every other archive is linked in place.
		if isInsideOutDir(libAbs) then
			if not fs.isdir(libDir) then fs.mkdirAll(libDir) end
			const dest = path.join(libDir, uniqueName(usedLibs, path.basename(libAbs)))
			if libAbs ~= dest and not fs.copy(libAbs, dest) then return end
			entry = dest
		end
		libs[#libs + 1] = entry
	end

	-- Same line format lde-core's staticlib reads (it cannot be required here:
	-- lde-build is a dependency of lde-core, not the other way around).
	local lines = { "v1", "artifact " .. artifact }
	for _, object in ipairs(objects) do lines[#lines + 1] = "object " .. object end
	for _, lib in ipairs(libs) do lines[#lines + 1] = "lib " .. lib end
	if not fs.isdir(staticDir) then fs.mkdirAll(staticDir) end
	assert(fs.write(path.join(staticDir, (artifact:gsub("[\\/]", "_")) .. ".meta"),
		table.concat(lines, "\n") .. "\n"), "failed to write static-link metadata for " .. artifact)
	return { path = outAbs, objects = objects, archives = libs }
end

--- WebAssembly has no shared libraries. The library a build script asks for is
--- an object file with all of its code, which has the names of what it exports.
---@param self lde.build.Instance
---@param linker string
---@param execArgs string[]
---@param execEnv table<string, string>?
---@return string output
local function linkWasmObject(self, linker, execArgs, execEnv)
	-- There is no address to be independent of: this only makes the code slower.
	const args = {}
	for _, arg in ipairs(execArgs) do
		if arg ~= "-fPIC" and arg ~= "-fpic" then args[#args + 1] = arg end
	end

	const linked, err = writeStaticObjects(self, args, execEnv)
	if not linked then error("cc failed: " .. (err or "nothing to link"), 0) end ---@cast linked -nil

	const linkArgs = { "-r", "-o", linked.path }
	for _, object in ipairs(linked.objects) do linkArgs[#linkArgs + 1] = object end
	linkArgs[#linkArgs + 1] = "--whole-archive"
	for _, lib in ipairs(linked.archives) do
		if lib:sub(1, 1) ~= "-" then linkArgs[#linkArgs + 1] = lib end
	end
	const code, stdout, stderr = process.exec(linker, linkArgs, { cwd = self.outDir, env = execEnv })
	const output = (stderr or "") .. (stdout or "")
	if code ~= 0 then error("linking failed: " .. output, 0) end
	return output
end

--- Compile with clang, prepending the cross-compile -target flag and (on Windows) the mingw bin dir to PATH.
---@param args string[] # compiler arguments, e.g. {"-c", "foo.c", "-o", "foo.o"}
function Instance:cc(args)
	const wasmLinker = self.ensureWasm ? self.ensureWasm() : nil
	local bin = self.gccBin
	local execArgs = args
	if self.targetFlag then
		execArgs = { self.targetFlag }
		for _, arg in ipairs(args) do execArgs[#execArgs + 1] = arg end
	end
	local execEnv
	if jit.os == "Windows" and bin ~= "gcc" then
		local mingwBinDir = path.dirname(bin)
		const curPath = os.getenv("PATH") or ""
		if not curPath:find(mingwBinDir, 1, true) then
			execEnv = { PATH = mingwBinDir .. ";" .. curPath }
		end
	end
	-- Headers of the Lua API for C modules, after all others. The compiler for the web has them already.
	if not wasmLinker and self.stubLib then
		for _, arg in ipairs(args) do
			if arg:match("%.[cC]$") or arg:match("%.cc$") or arg:match("%.cpp$") or arg:match("%.cxx$") then
				if type(self.stubLib) == "function" then self.stubLib = self.stubLib() end
				const withHeaders = { "-idirafter", path.join(path.dirname(path.dirname(self.stubLib --[[@as string]])), "include") }
				for _, given in ipairs(execArgs) do withHeaders[#withHeaders + 1] = given end
				execArgs = withHeaders
				break
			end
		end
	end
	if wasmLinker then
		for _, arg in ipairs(execArgs) do
			if arg == "-shared" then return "", linkWasmObject(self, wasmLinker, execArgs, execEnv) end
		end
	end

	-- A dev module (.so/.dylib/.dll) that calls lua_* links the fork's hidden
	-- trampolines instead of a LuaJIT copy: the calls go through the process's
	-- lde_sym registry, keeping one runtime. Static object builds (the compile
	-- path) never get the stub.
	if self.stubLib then
		local isShared = false
		for _, arg in ipairs(execArgs) do
			if arg == "-shared" or arg == "-dynamiclib" then isShared = true break end
		end
		if isShared then
			local stub = self.stubLib
			if type(stub) == "function" then
				stub = stub()
				self.stubLib = stub
			end
			local hasStub = false
			for _, arg in ipairs(execArgs) do
				if arg:find("liblde_stub.a", 1, true) then hasStub = true break end
			end
			if not hasStub then execArgs[#execArgs + 1] = stub end
		end
	end
	local code, stdout, stderr = process.exec(bin, execArgs, {
		cwd = self.outDir,
		env = execEnv,
	})
	if self.captureLog then self.captureLog:append(stdout or "", stderr or "") end
	if code ~= 0 then
		const output = (stderr or "") .. (stdout or "")
		-- The compiler never started: Windows fails the spawn itself (no exit code, the reason in
		-- stderr), while POSIX forks and the child exits without a word. A compiler that ran and
		-- failed always says why. On a system without one (a bare NixOS shell, a fresh container)
		-- this was an empty "cc failed:".
		if code == nil or output:match("^%s*$") then
			const reason = (code == nil and output ~= "") ? (" (" .. output .. ")") : ""
			error("cc failed: could not run the C compiler `" .. bin .. "`" .. reason
				.. ". Install gcc or clang, or set SEA_CC to the compiler to use.", 0)
		end
		error("cc failed: " .. output, 0)
	end
	writeStaticObjects(self, execArgs, execEnv)
	return stdout or "", stderr or ""
end

-- Host methods can't be called across the state boundary with the instance as self.
local GUEST_SOURCE = [==[
	local outDir, cacheDir, gccBin, target, features, depsList, pkgName, fetch, write, read, extract, copy, delete, move, exists, scan, sh, cc = ...
	-- Enabled feature flags, newline-joined: only primitives cross the boundary,
	-- so the host joins the list and the guest splits it back into a set.
	local featureSet = {}
	for flag in features:gmatch("[^\n]+") do
		featureSet[flag] = true
	end
	-- alias\tabsolute output dir per direct dependency, also joined by the host.
	local deps = {}
	for line in depsList:gmatch("[^\n]+") do
		local alias, dir = line:match("^(.-)\t(.*)$")
		if alias then deps[alias] = dir end
	end
	local build = {
		outDir   = outDir,
		cacheDir = cacheDir,
		gccBin   = gccBin,
		target   = target,
		features = featureSet,
		fetch    = function(self, url)        return fetch(url)         end,
		write    = function(self, rel, cnt)   write(rel, cnt)           end,
		read     = function(self, rel)        return read(rel)          end,
		extract  = function(self, rel, dest)  extract(rel, dest)        end,
		copy     = function(self, rel, dest)  copy(rel, dest)           end,
		delete   = function(self, rel)        delete(rel)               end,
		move     = function(self, rel, dest)  move(rel, dest)           end,
		exists   = function(self, rel)        return exists(rel)        end,
		scan     = function(self, rel, glob)
			-- Only primitives cross the host boundary, so the host joins the
			-- list and the guest splits it back apart.
			local files = {}
			for file in scan(rel, glob):gmatch("[^\n]+") do
				files[#files + 1] = file
			end
			return files
		end,
		sh       = function(self, cmd)        sh(cmd)                   end,
		cc       = function(self, args)       return cc(unpack(args))   end,
		--- True when the named feature flag is enabled for this build. Build
		--- scripts use this to decide what to emit -- which sources to compile,
		--- which backend .so to produce -- so a package can keep several
		--- backends in one repository and let a feature pick one.
		---@param name string
		---@return boolean
		feature  = function(self, name)       return featureSet[name] == true end,
		--- Absolute output directory of a direct dependency of the package being
		--- built -- readable at build time because the scheduler builds every
		--- dependency before its dependents. Use it to find a sibling package's
		--- headers or static libraries, e.g. build:dependency("mbedtls-sys").
		---@param alias string
		---@return string
		dependency = function(self, alias)
			local dir = deps[alias]
			if not dir then
				error("lde-build: '" .. tostring(alias) .. "' is not a dependency of " .. pkgName, 0)
			end
			return dir
		end,
	}
	package.preload["lde-build"] = function() return build end
	package.preload["lpm-build"] = function() return build end
]==]

--- The instance methods are passed into the guest as varargs; the chunk wires
--- them into the `lde-build` table via package.preload. Only primitives cross.
---@param state     lua.State
---@param outputDir string
---@param gccBin?   string # path to gcc binary; defaults to "gcc"
---@param target?   string # clang triple for build:target() (defaults to "unknown")
---@param targetFlag? string # clang -target flag prepended to cc invocations when cross-compiling
---@param captureLog lde.buildLog.Capture? # non-nil in compact mode: sh/cc output is captured instead of streamed
---@param featureFlags string[]? # enabled feature flags, for build:feature(name)
---@param stubLib (string|fun():string)? # liblde_stub.a for the build target
---@param ensureWasm (fun(): string)? # non-nil for a WebAssembly target: installs its compiler and returns the linker
---@param pkgName string? # package being built, for build:dependency() errors
---@param deps table<string, string>? # alias -> absolute output dir of each direct dependency
function Instance.setup(state, outputDir, gccBin, target, targetFlag, captureLog, featureFlags, stubLib, pkgName, deps, ensureWasm)
	const inst = Instance.new(outputDir, gccBin, target, targetFlag, captureLog, stubLib)
	inst.ensureWasm = ensureWasm
	table.sort(featureFlags or {})
	inst:setFeatures(featureFlags or {})

	-- Only primitives cross the state boundary: the host joins the map into
	-- "alias<TAB>dir" lines and the guest splits it back apart.
	local depLines = {}
	for alias, dir in pairs(deps or {}) do
		depLines[#depLines + 1] = alias .. "\t" .. dir
	end
	table.sort(depLines)

	state:load(GUEST_SOURCE, "@lde-build"):call(
		inst.outDir, inst.cacheDir, inst.gccBin, inst.target, table.concat(featureFlags or {}, "\n"),
		table.concat(depLines, "\n"), pkgName or "unknown",
		function(url)          return inst:fetch(url)     end,
		function(rel, content) inst:write(rel, content)   end,
		rel -> inst:read(rel),
		function(rel, dest)    inst:extract(rel, dest)    end,
		function(rel, dest)    inst:copy(rel, dest)       end,
		function(rel)          inst:delete(rel)           end,
		function(rel, dest)    inst:move(rel, dest)       end,
		rel -> inst:exists(rel),
		|rel, glob| -> table.concat(inst:scan(rel, glob), "\n"),
		function(cmd)          inst:sh(cmd)               end,
		function(...)          return inst:cc({ ... })    end
	)
end

return Instance

-- This file implements a 'mini' lde for the sake of bootstrapping an initial lde binary for a platform without requiring lde.
-- Dependencies:
--  - All: curl, tar
--  - Windows: Developer Mode or Administrator

local separator = package.config:sub(1, 1)

local function join(...)
	return table.concat({ ... }, separator)
end

local isWindows = separator == '\\'

local _P_WAIT = 0

-- On Windows, os.execute uses cmd.exe which doesn't understand Unix commands.
-- Use _spawnlp to invoke bash directly, bypassing cmd.exe entirely.
local function sh(cmd)
	if isWindows then
		local ffi = require("ffi")
		pcall(ffi.cdef, [[int _spawnlp(int mode, const char *cmdname, const char *arg0, ...);]])
		pcall(ffi.cdef, [[int _getpid(void);]])
		-- bash uses forward slashes; convert backslashes in the command string
		cmd = cmd:gsub("\\", "/")
		-- The -c command string round-trips through the Windows command line,
		-- whose parsing splits it on spaces before bash sees it. Hand the
		-- command to bash via a temp script instead: the script path is a
		-- single command-line token (quoted here, as _spawnlp concatenates its
		-- args raw), so the string reaches bash verbatim.
		local script = os.tmpname() .. "." .. tostring(ffi.C._getpid())
		local f = io.open(script, "wb")
		if f then f:write(cmd .. "\n"); f:close() end
		local res = ffi.C._spawnlp(_P_WAIT, "bash", "bash", '"' .. script .. '"', ffi.cast("char *", nil))
		os.remove(script)
		return res
	end
	return os.execute(cmd)
end

---@param path string
local function exists(path)
	local ok, _, code = os.rename(path, path)
	if not ok then
		return code == 13 -- permission denied means it exists
	end

	return true
end

---@param dir string
local function mkdir(dir)
	if exists(dir) then return end
	sh('mkdir -p "' .. dir .. '"')
end

---@type fun(src: string, dest: string)
local function mklink(src, dest)
	if exists(dest) then return end
	sh("ln -sf '" .. src .. "' '" .. dest .. "'")
end

---@type fun(path: string): string?
local function read(path)
	local handle = io.open(path, "rb")
	if not handle then return end
	local content = handle:read("*a")
	handle:close()
	return content
end

---@type fun(path: string, content: string)
local function write(path, content)
	local file = io.open(path, "wb")
	if not file then return end
	file:write(content)
	file:close()
end

---@type fun(path: string)
local function rm(path)
	sh('rm -rf "' .. path .. '"')
end

---@type fun(src: string, dest: string) # Recursive copy
local function copy(src, dest)
	if not exists(src) then return end
	sh('cp -rL "' .. src .. '" "' .. dest .. '"')
end

---@type fun(b: string): any? # Tiny json decoder with very basic support for what we will use in lde.json files
local function jsonDecode(b)
	local c = 0; local function d(e)
		local f, g, m = b:find("^%s*", c)
		if f and g then c = g + 1 end; f, g, m = b:find(e, c)
		if f and g then
			c = g + 1; return m or true
		end
	end; local h, i; local function j()
		local n = d("^(%d+%.?%d*)"); if n then return tonumber(n) end
		return d("^\"([^\"]*)\"") or h() or i() or d("^true") or (d("^false") and false)
	end; function h()
		if not d("^{") then return end; local k = {}
		while not d("^}") do
			local l = d("^\"([^\"]*)\"")
			d("^:"); k[l] = j(); d("^,")
		end; return k
	end; function i()
		if not d("^%[") then return end; local k = {}
		while not d("^%]") do
			k[#k + 1] = j()
			d("^,")
		end; return k
	end; return h()
end

local args = { ... }
local function pop() return table.remove(args, 1) end

---@class minilde.dep
---@field path string? # local package directory
---@field git string? # git repository URL
---@field commit string?
---@field branch string?
---@field version string? # registry: name defaults to the dep key, version is a semver constraint
---@field name string?

local tmpBase = os.getenv("TEMP") or os.getenv("TMPDIR") or "/tmp"
local tmpLDEDir = join(tmpBase, "lde")

local registryUrl = "https://raw.githubusercontent.com/lde-org/registry/master/packages/"

---@type fun(url: string): string?
local function httpGet(url)
	-- io.popen + curl can't handle large responses on Windows (the pipe write
	-- fails mid-transfer), so download to a temp file via sh instead.
	local tmp = os.tmpname() .. ".fetch"
	sh('curl -fsSL --retry 3 --retry-all-errors "' .. url .. '" -o "' .. tmp .. '"')
	local content = read(tmp)
	rm(tmp)
	return content ~= "" and content or nil
end

-- Version constraints, mirroring lde's semver package: "1.2.3" (exact),
-- "1.2"/"1.2.x" (prefix range), "^1.2.3", "~1.2", ">=1.2 <2", "^1 || ^2",
-- "latest". Prerelease and build suffixes never take part in a comparison.

---@param v string
---@return integer, integer, integer, integer? # major, minor, patch, parts (3 exact, fewer = prefix, nil malformed)
local function parseVersion(v)
	v = v:match("^([^%-%+]+)") or v -- drop -prerelease / +build
	v = v:gsub("%.[xX*]$", "") -- "1.2.x" -> "1.2"
	if v == "" or v == "*" or v == "x" or v == "X" then return 0, 0, 0, 0 end

	local major, minor, patch = v:match("^(%d+)%.(%d+)%.(%d+)$")
	if major then return tonumber(major) or 0, tonumber(minor) or 0, tonumber(patch) or 0, 3 end
	major, minor = v:match("^(%d+)%.(%d+)$")
	if major then return tonumber(major) or 0, tonumber(minor) or 0, 0, 2 end
	major = v:match("^(%d+)$")
	if major then return tonumber(major) or 0, 0, 0, 1 end
	return 0, 0, 0, nil
end

---@param a (number?)[]
---@param b (number?)[]
---@return integer # negative when a is older than b
local function compareTuple(a, b)
	for i = 1, 3 do
		const ai, bi = a[i] or 0, b[i] or 0
		if ai ~= bi then return ai - bi end
	end
	return 0
end

---@param a string
---@param b string
local function compareVersions(a, b)
	return compareTuple({ parseVersion(a) }, { parseVersion(b) })
end

--- Expands one comparator into the range it allows.
---@param op string # "", "=", ">", ">=", "<", "<=", "^", "~", "~>"
---@param spec string
---@return boolean, integer[]?, boolean?, integer[]?, boolean? # isUnderstood, lower, lowerInc, upper, upperInc
local function expand(op, spec)
	local major, minor, patch, parts = parseVersion(spec)
	if not parts then return false end
	if parts == 0 then return true end -- wildcard: no bounds at all

	local lower = { major, minor, patch }
	local isExactVersion = parts == 3
	-- The version that opens the next prefix ("0.1" -> "0.2.0"): a prefix
	-- names every version in it, an exact version only itself.
	local prefix = parts == 1 and { major + 1, 0, 0 } or (parts == 2 and { major, minor + 1, 0 } or lower)

	if op == ">=" then return true, lower, true end
	if op == ">" then
		-- ">1.2" excludes the whole 1.2 prefix, so it starts at 1.3.0.
		if isExactVersion then return true, lower, false end
		return true, prefix, true
	end
	if op == "<" then return true, nil, nil, lower, false end
	if op == "<=" then
		if isExactVersion then return true, nil, nil, lower, true end
		return true, nil, nil, prefix, false
	end
	if op == "^" then
		-- Caret keeps the leftmost non-zero part: "^1.2.3" allows all of 1.x,
		-- while "^0.2.3" is restricted to 0.2.x.
		local upper
		if major > 0 then upper = { major + 1, 0, 0 }
		elseif parts == 1 then upper = { 1, 0, 0 }
		elseif parts == 2 or minor > 0 then upper = { 0, minor + 1, 0 }
		else upper = { 0, 0, patch + 1 } end
		return true, lower, true, upper, false
	end
	if op == "~" or op == "~>" then
		-- Tilde allows patch-only changes, or the whole major without a minor.
		local upper = parts == 1 and { major + 1, 0, 0 } or { major, minor + 1, 0 }
		return true, lower, true, upper, false
	end
	if op == "" or op == "=" then
		if isExactVersion then return true, lower, true, lower, true end
		return true, lower, true, prefix, false
	end
	return false
end

--- True when `version` satisfies `constraint`. A malformed constraint
--- satisfies nothing, so a typo can never resolve to a surprise version.
---@param version string
---@param constraint string
---@return boolean
local function satisfies(version, constraint)
	if constraint == "" or constraint == "latest" then return true end -- unbounded
	local candidate = { parseVersion(version) }
	for alternative in constraint:gmatch("[^|]+") do
		-- Comparators are separated by spaces and/or commas, and ">= 1.2"
		-- writes the operator apart from its version: glue those back.
		alternative = alternative:gsub(",", " "):gsub("([<>=~^]+)%s+", "%1")
		local isMatch = true
		for token in alternative:gmatch("%S+") do
			local op, spec = token:match("^([<>=~^]*)(.*)$")
			local isUnderstood, lower, lowerInc, upper, upperInc = expand(op, spec)
			if not isUnderstood then return false end
			-- 1 and -1 stand in for an unbounded side, which accepts anything.
			local lowCmp = lower and compareTuple(candidate, lower) or 1
			local upCmp = upper and compareTuple(candidate, upper) or -1
			if lowCmp < 0 or (lowCmp == 0 and not lowerInc) or upCmp > 0 or (upCmp == 0 and not upperInc) then
				isMatch = false
				break
			end
		end
		if isMatch then return true end
	end
	return false
end

--- Resolves a registry dependency's version field to a commit, mirroring lde's
--- Registry:resolveVersion: an exact version must be published as-is, while a
--- range ("^0.1.0", "0.1", ">=1.2 <2", "latest") picks the newest version it
--- allows.
---@param versions table<string, string>
---@param constraint string
---@return string? version
---@return string? commit
local function resolveVersion(versions, constraint)
	if versions[constraint] then return constraint, versions[constraint] end
	-- Pins that merely look exact (semver.isExact) never resolve to a nearby release.
	if constraint:find("^%d+%.%d+%.%d+") then return nil end

	local best
	for v in pairs(versions) do
		if satisfies(v, constraint) and (not best or compareVersions(v, best) > 0) then best = v end
	end
	return best, best and versions[best]
end

--- Downloads a git repo tarball (branch or commit ref) to tmpLDEDir/git/<name>.
---@param name string
---@param url string
---@param ref string
local function fetchGitRepo(name, url, ref)
	url = url:gsub("%.git$", "")

	local finalDir = join(tmpLDEDir, "git", name)
	if not exists(finalDir) then
		local tarballUrl = url .. "/archive/" .. ref .. ".tar.gz"
		local tarball = join(tmpLDEDir, "tar", name)
		-- --retry: codeload truncates downloads intermittently
		local curlOk = sh('curl -fsSL --retry 3 --retry-all-errors "' .. tarballUrl .. '" -o "' .. tarball .. '"')
		assert(curlOk == 0 or curlOk == true, "failed to download " .. tarballUrl)
		mkdir(finalDir)

		-- tar misparses drive-letter paths (C:\...) as remote hosts on some
		-- tar builds; cd into tmpLDEDir first so -f and -C only see relative
		-- paths.
		local tarOk = sh('cd "' .. tmpLDEDir .. '" && tar -xzf "tar/' .. name .. '" --strip-components=1 -C "git/' .. name .. '"')
		assert(tarOk == 0 or tarOk == true, "failed to extract tarball for " .. name .. " — repo may use submodules (not supported in bootstrap mode)")
	end

	return finalDir
end

local ffi = require("ffi")
local setenv ---@type fun(name: string, value: string)
local chdir ---@type fun(dir: string)
local getcwd ---@type fun(): string
ffi.cdef [[void _exit(int status);]]
if isWindows then
	ffi.cdef [[int _putenv_s(const char *name, const char *value);]]
	setenv = function(name, value) ffi.C._putenv_s(name, value) end
	ffi.cdef [[int _chdir(const char *dirname);]]
	chdir = function(dir) return ffi.C._chdir(dir) end
	ffi.cdef [[int _getcwd(char *buffer, size_t size);]]
	getcwd = function()
		local buffer = ffi.new("char[?]", 1024)
		ffi.C._getcwd(buffer, 1024)
		return ffi.string(buffer)
	end
else
	ffi.cdef [[int setenv(const char *name, const char *value, int overwrite);]]
	setenv = function(name, value) ffi.C.setenv(name, value, 1) end
	ffi.cdef [[int chdir(const char *path);]]
	chdir = function(dir) return ffi.C.chdir(dir) end
	ffi.cdef [[char *getcwd(char *buf, size_t size);]]
	getcwd = function()
		local buffer = ffi.new("char[?]", 1024)
		ffi.C.getcwd(buffer, 1024)
		return ffi.string(buffer)
	end
end

-- Resolve this script's absolute path: launchers (which re-invoke luajit from
-- an arbitrary cwd) need to point at it, and they're written next to it.
local scriptPath = arg and arg[0] or ""
if not (scriptPath:sub(1, 1) == "/" or scriptPath:match("^%a:")) then
	scriptPath = join(getcwd(), scriptPath)
end

--- Writes a launcher executable that runs `luajit <this script> "$@"`, so
--- lde-core can spawn `minilde __build-pkg ...` during bootstrap: env.execPath()
--- resolves to the luajit binary, which can't take a script argument, so the
--- spawn must go through a script that re-invokes luajit with this file first.
--- Returns the launcher path, or nil when it couldn't be written.
local function ensureLauncher()
	local dir = scriptPath:match("^(.*)[/\\][^/\\]*$") or "."
	local launcher = join(dir, isWindows and "minilde.cmd" or "minilde.sh")
	if isWindows then
		write(launcher, "@echo off\r\nluajit \"" .. scriptPath .. "\" %*\r\nexit /b %errorlevel%\r\n")
	else
		local quoted = scriptPath:gsub("'", "'\\''")
		write(launcher, "#!/bin/sh\nexec luajit '" .. quoted .. "' \"$@\"\n")
		sh('chmod +x "' .. launcher .. '"')
	end
	return exists(launcher) and launcher or nil
end

--- Runs a package's build.lua with an lde-build context bound to outputDir.
--- Does not copy src or recurse into dependencies (the caller handles those).
---@param packagePath string
---@param outputDir string
---@return boolean ok
---@return string? err
local function runBuildScript(packagePath, outputDir)
	setenv("LDE_OUTPUT_DIR", outputDir)
	setenv("LPM_OUTPUT_DIR", outputDir)
	-- Expose the C compiler to build scripts (cmake reads CC): lde-core does
	-- the same, and without it a SEA_CC override (e.g. musl-gcc) never
	-- reaches the cmake-based sys packages.
	local seaCC = os.getenv("SEA_CC")
	if seaCC and seaCC ~= "" then setenv("CC", seaCC) end

	---@class minilde.build
	local build = {}
	build.__index = build

	local isMusl = false
	if jit.os == "Linux" then
		local h = io.popen("ls /lib/ld-musl-*.so.1 2>/dev/null || ls /usr/lib/ld-musl-*.so.1 2>/dev/null")
		isMusl = h and h:read("*a"):match("%S") ~= nil
		if h then h:close() end
	end

	local arch = jit.arch == "arm64" and "aarch64" or (jit.arch == "x64" and "x86-64" or jit.arch)
	build.target = arch .. "-" .. jit.os:lower() .. (jit.os == "Linux" and (isMusl and "-musl" or "-gnu") or "")

	---@format disable-next
	do
		---@param url string
		function build:fetch(url)
			return assert(httpGet(url), "failed to fetch " .. url)
		end
		--- lde takes absolute paths as well.
		---@param file string
		local function at(file)
			return (file:find("^[/\\]") or file:find("^%a:")) and file or join(outputDir, file)
		end
		function build:write(rel, content) write(at(rel), content) end
		function build:read(rel) return read(at(rel)) end
		function build:extract(rel, dest)
			mkdir(at(dest))
			-- cd first: tar misparses drive-letter paths as remote hosts
			sh('cd "' .. outputDir .. '" && tar -xzf "' .. rel .. '" -C "' .. dest .. '"')
		end
		function build:copy(rel, dest) copy(at(rel), at(dest)) end
		function build:delete(rel) rm(at(rel)) end
		function build:move(rel, dest) os.rename(at(rel), at(dest)) end
		function build:exists(rel) return exists(at(rel)) end
		function build:env(name) return os.getenv(name) end
		function build:commit() return nil end
		function build:sh(cmd)
			local res = sh(cmd)
			assert(res == 0 or res == true, "failed to execute " .. cmd)
		end
		function build:cc(args)
			local cc = os.getenv("SEA_CC") or os.getenv("CC") or ""
			local compiler = cc ~= "" and cc or "gcc"
			local cmd = compiler .. " " .. table.concat(args, " ")
			local res = sh(cmd)
			assert(res == 0 or res == true, "cc failed: " .. cmd)
		end
	end

	package.loaded["lde-build"] = setmetatable({ outDir = outputDir, packageDir = packagePath }, build)

	local oldDir = getcwd()
	chdir(packagePath)
	local ok, err = pcall(dofile, join(packagePath, "build.lua"))
	chdir(oldDir)
	return ok, err
end

---@param packagePath string
---@param targetDir string
---@param alias? string # install name in targetDir: the require key for deps, the package name for the root
local function buildPackage(packagePath, targetDir, alias)
	local config = jsonDecode(assert(read(join(packagePath, "lde.json")) or read(join(packagePath, "lpm.json")),
		"No lde.json at " .. packagePath)) --[[@as { name: string, dependencies: { [string]: minilde.dep } }]]
	alias = alias or config.name

	mkdir(targetDir)
	if exists(join(packagePath, "build.lua")) then
		local outputDir = join(targetDir, alias)

		copy(join(packagePath, "src"), outputDir)
		local ok, err = runBuildScript(packagePath, outputDir)
		if not ok then error(err or "build failed", 0) end
	else
		mklink(join(packagePath, "src"), join(targetDir, alias))
	end

	if not config.dependencies then return config end

	for name, dep in pairs(config.dependencies) do
		---@format disable-next
		if dep.path then
			buildPackage(join(packagePath, dep.path), targetDir, name)
		elseif dep.git then -- downloads to tmpLDEDir/git/<name> then build to target
			buildPackage(fetchGitRepo(name, dep.git, dep.commit or dep.branch or "master"), targetDir, name)
		elseif dep.version then -- registry: portfile maps each version to a git repo + commit
			local packageName = dep.name or name
			local portfileUrl = registryUrl .. packageName .. ".json"
			local portfile = assert(jsonDecode(assert(httpGet(portfileUrl), "failed to fetch " .. portfileUrl)), "invalid portfile for " .. packageName)
			local _, commit = resolveVersion(portfile.versions or {}, dep.version)
			assert(commit, "no version of '" .. packageName .. "' satisfies: " .. (dep.version or ""))

			local gitUrl = assert(portfile.git, "portfile for '" .. packageName .. "' has no git URL")
			buildPackage(fetchGitRepo(name, gitUrl, commit), targetDir, name)
		else
			error("Unknown dependency type: " .. name)
		end
	end

	return config
end

if #args == 0 then
	print("Usage: minilde [-C <dir>] <command>")
	print("Commands:")
	print("  run: build and run the package")

	return
end

-- -C <dir>: change working directory before doing anything
if args[1] == "-C" then
	table.remove(args, 1)
	local dir = assert(table.remove(args, 1), "minilde: -C requires a directory argument")
	assert(chdir(dir) == 0, "minilde: -C: cannot chdir to '" .. dir .. "'")
end

local command = pop()

-- Hidden build worker, mirroring `lde __build-pkg <pkgDir> <outDir> [<target>]`.
-- lde-core spawns it with env.execPath() to overlap native builds; under
-- bootstrap that resolves to luajit + this script, so the route must exist here.
if command == "__build-pkg" then
	local pkgDir = assert(pop(), "__build-pkg: missing package dir")
	local outDir = assert(pop(), "__build-pkg: missing output dir")
	pop() -- target name: bootstrap compiles for the host, so ignore it
	if not exists(join(pkgDir, "build.lua")) then
		io.stderr:write("__build-pkg: no build.lua at " .. pkgDir .. "\n")
		os.exit(1)
	end
	mkdir(outDir)
	local ok, err = runBuildScript(pkgDir, outDir)
	if not ok then
		io.stderr:write(tostring(err) .. "\n")
		os.exit(1)
	end
	return
end

if command == "run" then
	local cwd = getcwd()
	mkdir(join(tmpLDEDir, "tar")) -- -p also creates tmpLDEDir
	mkdir(join(tmpLDEDir, "git"))
	local config = assert(buildPackage(cwd, join(cwd, "target")))

	-- lde-core spawns its build worker with env.execPath(); during bootstrap
	-- that is the luajit binary, which can't take a script argument. Point it
	-- at our launcher so the worker becomes `minilde __build-pkg ...`.
	local launcher = ensureLauncher()
	if launcher then setenv("LDE_BIN", launcher) end

	write(join(cwd, "target", ".skip"), "") -- tell lde to skip building

	package.path = join(cwd, "target", "?.lua") .. ";" ..
		join(cwd, "target", "?", "init.lua") .. ";" ..
		package.path
	package.cpath = join(cwd, "target", "?.so") .. ";" ..
		join(cwd, "target", "?.dll") .. ";" ..
		join(cwd, "target", "?.dylib") .. ";" ..
		package.cpath

	local extraArgs = {}
	local foundSep = false
	for _, v in ipairs(args) do
		if foundSep then
			extraArgs[#extraArgs + 1] = v
		elseif v == "--" then
			foundSep = true
		end
	end
	_G.arg = extraArgs

	local chunk = loadfile(join(cwd, "target", config.name, "init.lua"))
	if chunk then
		chunk(unpack(extraArgs))
	end

	-- TODO: Figure out why luajit cleanup causes a segfault without this
	ffi.C._exit(0)
end

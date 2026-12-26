--- Compile-target resolution: the release target table, host triple probing
--- and the per-target LuaJIT dist cache. The `sea` facade re-exports these.

const Target = {}

const uniqueSuffix = require("util.system").uniqueSuffix
const process = require("process")
local path = require("path")
local env = require("env")
const fs = require("fs")
const jit = require("jit")
const ansi = require("ansi")

const util = require("util")
const lock = require("dirlock")

const curl = util.lazy(|| -> require("curl-sys"))
const Archive = util.lazy(|| -> require("archive"))

local ljDistRepo = "lde-org/luajit"
local ljDistTag = "latest"
-- LuaJIT has no port to WebAssembly: web targets use lunajit, a compatible VM.
const lunajitDistRepo = "lunajit/lunajit"
const lunajitDistTag = "nightly"
-- The packages for the web use what the host has, and the dist is only downloaded once: raise this when they
-- need a newer one.
const webDistRevision = 2

local function getPlatformArch()
	local platform = jit.os == "Linux" and "linux"
		or jit.os == "Windows" and "windows"
		or jit.os == "OSX" and "macos"
		or jit.os == "BSD" and "freebsd"
		or error("Unsupported platform: " .. jit.os)

	local arch = jit.arch == "x64" and "x86-64"
		or jit.arch == "arm64" and "aarch64"
		or error("Unsupported architecture: " .. jit.arch)

	return platform, arch
end

--- Parse arch and libc from a compiler's -dumpmachine output.
--- Returns nil for both if the platform doesn't use a libc triplet component
--- (OSX, FreeBSD).
--- On Linux, derives arch from the triplet so cross-compilers (e.g. Android NDK) work correctly.
---@param compiler string
---@return string|nil arch  -- e.g. "x86-64" or "aarch64"
---@return "musl" | "gnu" | "android" | nil libc
local function getTargetFromCompiler(compiler)
	if jit.os == "OSX" or jit.os == "BSD" then return nil, nil end
	if jit.os == "Windows" then return nil, "gnu" end

	---@type string?
	local arch

	-- Use the compiler's -dumpmachine to get the target triplet.
	local code, out = process.exec(compiler, { "-dumpmachine" })
	if code == 0 and out and out ~= "" then
		out = out:match("^%s*(.-)%s*$")

		if out:find("^x86_64") or out:find("^x86%-64") then
			arch = "x86-64"
		elseif out:find("^aarch64") then
			arch = "aarch64"
		end

		local libc
		if out:find("android", 1, true) then
			libc = "android"
		elseif out:find("musl", 1, true) then
			libc = "musl"
		elseif out:find("gnu", 1, true) then
			libc = "gnu"
		end

		if arch and libc then
			return arch, libc
		end
	end

	const lddPatterns = { ["musl"] = "musl", ["gnu"] = "GNU libc" }

	local _, lddout = process.exec("ldd", { "--version" })
	for libc, pattern in pairs(lddPatterns) do
		if string.find(lddout or "", pattern, 1, true) then return arch, libc end
	end

	io.stderr:write("[sea] warning: could not detect target from compiler '" .. compiler .. "', defaulting to gnu\n")

	return arch, "gnu"
end

---@class sea.Target
---@field name string # release target name, e.g. "linux-x86-64"
---@field platform string # "linux" | "windows" | "macos" | "freebsd" — also the LuaJIT dist platform
---@field arch string # "x86-64" | "aarch64"
---@field libc? string # "gnu" | "musl" | "android"; nil on macos/freebsd (no libc component in the dist name)
---@field triple string # clang -target used for cross compilation
---@field kind? "exe" | "apk" | "aab" | "app" | "web" # artifact the target produces
---@field android? boolean # Android target (bionic); used by the APK builder
---@field apiLevel? number # Android API level for APK targets
---@field abi? string # Android ABI directory, e.g. arm64-v8a
---@field ios? boolean # iOS target (device or simulator); used by the app builder
---@field sdk? "iphoneos" | "iphonesimulator" # Xcode SDK an iOS target compiles against

-- The targets lde ships in GitHub releases (see .github/workflows/release.yml).
-- Cross-compiling to one of these uses clang's --target (or, for iOS, Xcode's
-- SDK through xcrun with -target/-isysroot) and the target's LuaJIT dist; the
-- compiler (and its sysroot, when the target needs one) is resolved
-- automatically — the bundled toolchain covers Windows targets.
Target.targets = {
	["linux-x86-64"]    = { name = "linux-x86-64",    platform = "linux",   arch = "x86-64",  libc = "gnu",     triple = "x86_64-linux-gnu" },
	["linux-aarch64"]   = { name = "linux-aarch64",   platform = "linux",   arch = "aarch64", libc = "gnu",     triple = "aarch64-linux-gnu" },
	["windows-x86-64"]  = { name = "windows-x86-64",  platform = "windows", arch = "x86-64",  libc = "gnu",     triple = "x86_64-w64-windows-gnu" },
	["windows-aarch64"] = { name = "windows-aarch64", platform = "windows", arch = "aarch64", libc = "gnu",     triple = "aarch64-w64-windows-gnu" },
	["macos-x86-64"]    = { name = "macos-x86-64",    platform = "macos",   arch = "x86-64",                  triple = "x86_64-apple-darwin" },
	["macos-aarch64"]   = { name = "macos-aarch64",   platform = "macos",   arch = "aarch64",                 triple = "aarch64-apple-darwin" },
	["freebsd-x86-64"]  = { name = "freebsd-x86-64",  platform = "freebsd", arch = "x86-64",                  triple = "x86_64-unknown-freebsd" },
	["freebsd-aarch64"] = { name = "freebsd-aarch64", platform = "freebsd", arch = "aarch64",                 triple = "aarch64-unknown-freebsd" },
	["android-aarch64"] = { name = "android-aarch64", platform = "linux",   arch = "aarch64", libc = "android", triple = "aarch64-linux-android24", android = true, apiLevel = 24, abi = "arm64-v8a" },
	["android-aarch64-apk"] = { name = "android-aarch64-apk", platform = "linux", arch = "aarch64", libc = "android", triple = "aarch64-linux-android24", kind = "apk", android = true, apiLevel = 24, abi = "arm64-v8a" },
	["android-aarch64-aab"] = { name = "android-aarch64-aab", platform = "linux", arch = "aarch64", libc = "android", triple = "aarch64-linux-android24", kind = "aab", android = true, apiLevel = 24, abi = "arm64-v8a" },
	["android-x86-64"] = { name = "android-x86-64", platform = "linux",   arch = "x86-64",  libc = "android", triple = "x86_64-linux-android24", android = true, apiLevel = 24, abi = "x86_64" },
	["android-x86-64-apk"] = { name = "android-x86-64-apk", platform = "linux", arch = "x86-64", libc = "android", triple = "x86_64-linux-android24", kind = "apk", android = true, apiLevel = 24, abi = "x86_64" },
	["android-x86-64-aab"] = { name = "android-x86-64-aab", platform = "linux", arch = "x86-64", libc = "android", triple = "x86_64-linux-android24", kind = "aab", android = true, apiLevel = 24, abi = "x86_64" },
	-- iOS. The platform doubles as the LuaJIT dist platform name, so a simulator
	-- target resolves libluajit-ios-simulator-<arch> and a device target
	-- libluajit-ios-<arch> (the release layout: libluajit-<platform>-<arch>).
	["ios-aarch64"] = { name = "ios-aarch64", platform = "ios", arch = "aarch64", triple = "arm64-apple-ios15.0", ios = true, sdk = "iphoneos" },
	["ios-aarch64-app"] = { name = "ios-aarch64-app", platform = "ios", arch = "aarch64", triple = "arm64-apple-ios15.0", kind = "app", ios = true, sdk = "iphoneos" },
	["ios-sim-aarch64"] = { name = "ios-sim-aarch64", platform = "ios-simulator", arch = "aarch64", triple = "arm64-apple-ios15.0-simulator", ios = true, sdk = "iphonesimulator" },
	["ios-sim-aarch64-app"] = { name = "ios-sim-aarch64-app", platform = "ios-simulator", arch = "aarch64", triple = "arm64-apple-ios15.0-simulator", kind = "app", ios = true, sdk = "iphonesimulator" },
	["ios-sim-x86-64"] = { name = "ios-sim-x86-64", platform = "ios-simulator", arch = "x86-64", triple = "x86_64-apple-ios15.0-simulator", ios = true, sdk = "iphonesimulator" },
	["ios-sim-x86-64-app"] = { name = "ios-sim-x86-64-app", platform = "ios-simulator", arch = "x86-64", triple = "x86_64-apple-ios15.0-simulator", kind = "app", ios = true, sdk = "iphonesimulator" },
	-- A directory of static files for a web server.
	["web"] = { name = "web", platform = "web", arch = "wasm32", triple = "wasm32-unknown-emscripten", kind = "web" },
}

--- Look up a release target by name.
---@param name string
---@return sea.Target? target
---@return string? err # lists the valid names when the target is unknown
function Target.getTarget(name)
	local target = Target.targets[name]
	if not target then
		local names = {}
		for n in pairs(Target.targets) do names[#names + 1] = n end
		table.sort(names)
		return nil, "Unknown compile target '" .. name .. "' (expected one of: " .. table.concat(names, ", ") .. ")"
	end
	return target
end

--- The host platform/arch/libc, shaped like a target (no name/triple).
---@param compiler? string
---@return { platform: string, arch: string, libc: string|nil }
function Target.getHostTarget(compiler)
	local platform, hostArch = getPlatformArch()
	local probeArch, libc = getTargetFromCompiler(compiler or env.var("SEA_CC") or "gcc")
	return { platform = platform, arch = probeArch or hostArch, libc = libc }
end

--- Whether a target matches the host (a native build, not a cross compile).
---@param target sea.Target
function Target.isHostTarget(target)
	if target.kind == "apk" or target.kind == "aab" or target.kind == "app" or target.kind == "web" or target.ios then return false end
	const host = Target.getHostTarget()
	return target.platform == host.platform
		and target.arch == host.arch
		and (target.libc or "") == (host.libc or "")
end

--- The clang triple for a target, or the host triple when native (derived
--- from the compiler's -dumpmachine, falling back to jit-derived defaults).
---@param target? sea.Target
---@param compiler? string
---@return string
function Target.getTriple(target, compiler)
	if target then return target.triple end

	local compiler = compiler or env.var("SEA_CC") or "gcc"
	local _, out = process.exec(compiler, { "-dumpmachine" })
	if out and out ~= "" then
		local triple = out:match("^%s*(.-)%s*$")
		if triple and triple ~= "" then return triple end
	end

	local platform, arch = getPlatformArch()
	const tripleArch = arch == "aarch64" and "aarch64" or "x86_64"
	return (platform == "windows" and (tripleArch .. "-w64-windows-gnu"))
		or (platform == "macos" and (tripleArch .. "-apple-darwin"))
		or (platform == "freebsd" and (tripleArch .. "-unknown-freebsd"))
		or (tripleArch .. "-linux-gnu")
end

local function getLuajitCacheDir()
	return path.join(util.ldeHome(), "luajit")
end

Target.getLuajitCacheDir = getLuajitCacheDir

--- Downloads the LuaJIT dist `distName` into the cache.
---@param distName string
---@param targetDir string
---@param ljLabel string
---@param target? sea.Target
---@param handle dirlock.Lock?
local function downloadLuajit(distName, targetDir, ljLabel, target, handle)
	const cacheDir = getLuajitCacheDir()
	const tarballName = distName .. ".tar.gz"
	local downloadUrl = string.format(
		"https://github.com/%s/releases/download/%s/%s",
		target?.kind == "web" and lunajitDistRepo or ljDistRepo,
		target?.kind == "web" and lunajitDistTag or ljDistTag,
		tarballName
	)
	-- Both paths are private to this process: the lock can be taken over from one
	-- that is only slow, and then racing downloads must not truncate each other or
	-- delete a tarball that is still being extracted. The finished tree is moved in
	-- atomically instead.
	const token = uniqueSuffix()
	local tarballPath = path.join(cacheDir, tarballName .. ".part-" .. token)
	local tmpDir = path.join(cacheDir, distName .. ".tmp-" .. token)

	const bar = ansi.progress("Downloading " .. ljLabel, { indent = false })
	const touch, onProgress = lock.toucher(handle), ansi.downloadProgress(bar)
	local ok, dlErr = curl().download(downloadUrl, tarballPath, {
		url = downloadUrl,
		progress = function(...)
			touch()
			return onProgress(...)
		end,
	})
	if not ok then
		bar:fail("Downloading " .. ljLabel)
		fs.delete(tarballPath)
		-- The iOS dists are published by the LuaJIT fork's `latest` release like
		-- every other platform; when they are missing the raw download error is
		-- just a status code, so name the tarball that was expected.
		const iosHint = target?.ios
			and ("\n[sea] iOS LuaJIT dist '" .. tarballName .. "' was not found at " .. downloadUrl
				.. ". The iOS dists (libluajit-ios-aarch64, libluajit-ios-simulator-aarch64, "
				.. "libluajit-ios-simulator-x86-64) are published by the LuaJIT fork's 'latest' release; "
				.. "if they are missing there they have not been published yet.")
			or ""
		error("Failed to download LuaJIT from " .. downloadUrl .. ": " .. (dlErr or "") .. iosHint)
	end
	bar:done("Downloaded " .. ljLabel)

	fs.rmdir(tmpDir)
	fs.mkdirAll(tmpDir)
	local ok, err = Archive().new(tarballPath):extract(tmpDir)
	if ok and not fs.exists(path.join(targetDir, "include", "lua.h")) then
		-- A concurrent build may have installed the same dist first; its tree is
		-- identical, so leave it alone rather than replacing a directory another
		-- process may already be linking against.
		-- A lost race is fine: the winner installed the same tree, and deleting it
		-- here (the error path below does) would pull it out from under a process
		-- that may already be linking against it.
		const moved, moveErr = fs.move(path.join(tmpDir, distName), targetDir)
		if not moved and not fs.exists(path.join(targetDir, "include", "lua.h")) then
			ok, err = false, "could not move LuaJIT dist into place: " .. tostring(moveErr)
		end
	end
	fs.rmdir(tmpDir)
	fs.delete(tarballPath)

	if not ok or not fs.exists(path.join(targetDir, "include", "lua.h")) then
		-- The cache outlives this process now, so a half-extracted dist must not
		-- stay behind: the next build trusts include/lua.h as the only check and
		-- would link against a truncated libluajit.a.
		fs.rmdir(targetDir)
		error("Failed to extract LuaJIT from " .. tarballPath .. ": " .. (err or "incomplete dist"))
	end
end

---@param compiler? string
---@param target? sea.Target # cross-compile target; nil = native host build
local function getLuajitPath(compiler, target)
	local compiler = compiler or env.var("SEA_CC") or "gcc"

	local cacheDir = getLuajitCacheDir()
	local platform, hostArch = getPlatformArch()
	local arch, libc
	if target then
		platform = target.platform
		arch = target.arch
		libc = target.libc
	else
		const compilerArch, probeLibc = getTargetFromCompiler(compiler)
		arch = compilerArch or hostArch
		libc = probeLibc
	end

	local distParts = { "libluajit", platform, arch }
	if libc then distParts[#distParts + 1] = libc end
	const distName = table.concat(distParts, "-")
	local targetDir = path.join(cacheDir, target?.kind == "web" ? distName .. "-" .. webDistRevision : distName)

	if fs.exists(path.join(targetDir, "include", "lua.h")) then
		return targetDir
	end

	-- Packages build in parallel, and on a clean machine they all get here at once:
	-- one downloads while the others wait.
	const handle = lock.acquire(targetDir)
	local ok, err = true, nil
	if not fs.exists(path.join(targetDir, "include", "lua.h")) then
		ok, err = pcall(downloadLuajit, distName, targetDir,
			"luajit for " .. (target?.name ?? (platform .. "-" .. arch)), target, handle)
	end
	lock.release(handle)
	if not ok then error(err, 0) end

	return targetDir
end

Target.getLuajitPath = getLuajitPath

--- Trim leading/trailing whitespace from command output.
---@param value string?
local function trim(value)
	return (value or ""):match("^%s*(.-)%s*$")
end

--- The Xcode SDK name an iOS target builds against ("iphoneos" for device,
--- "iphonesimulator" for the simulator).
---@param target sea.Target
---@return string
function Target.getIOSSdk(target)
	return target.sdk or (target.platform == "ios" and "iphoneos" or "iphonesimulator")
end

--- Run xcrun for the target's SDK, returning trimmed stdout. iOS builds only
--- exist on macOS with Xcode installed: everywhere else this raises a clear error
--- instead of a missing-tool failure deep in a compile.
---@param target sea.Target
---@param args string[]
---@return string
local function xcrun(target, args)
	if jit.os ~= "OSX" then
		error("iOS builds require macOS with Xcode (xcrun), but the host is " .. jit.os .. ". Compile iOS targets on a macOS runner.", 0)
	end
	const sdk = Target.getIOSSdk(target)
	local argv = { "--sdk", sdk }
	for _, arg in ipairs(args) do argv[#argv + 1] = arg end
	local code, stdout, stderr = process.exec("xcrun", argv)
	if code ~= 0 then
		error("xcrun --sdk " .. sdk .. " " .. table.concat(args, " ") .. " failed: " .. trim(stderr or stdout), 0)
	end
	const value = trim(stdout)
	if value == "" then
		error("xcrun --sdk " .. sdk .. " " .. table.concat(args, " ") .. " printed nothing; is Xcode installed?", 0)
	end
	return value
end

--- The SDK's clang binary (`xcrun --sdk <sdk> --find clang`).
---@param target sea.Target
---@return string
function Target.getIOSClang(target)
	return xcrun(target, { "--find", "clang" })
end

--- The SDK sysroot (`xcrun --sdk <sdk> --show-sdk-path`): passed as -isysroot so
--- a bare clang finds UIKit, Foundation and the Darwin libc.
---@param target sea.Target
---@return string
function Target.getIOSSysroot(target)
	return xcrun(target, { "--show-sdk-path" })
end

return Target

--- What the sandbox of a build may use: its own directories, the system, and the tools.
const env = require("env")
const fs = require("fs")
const path = require("path")

const apple = require("lde-core.native.apple")
const getToolSearchPath = require("lde-core.native.search-path")
const dirs = require("lde-core.home.dirs")
const toolchain = require("lde-core.native.toolchain")

const confinement = {}

--- Where a system keeps its programs, headers and settings. Paths which do not exist are left out.
const SYSTEM = {
	"/usr", "/bin", "/sbin", "/lib", "/lib32", "/lib64", "/libx32", "/opt", "/etc", "/nix/store", "/gnu/store",
	"/run/current-system", "/home/linuxbrew/.linuxbrew", "/dev/urandom", "/dev/random", "/sys/devices/system/cpu",
	"/proc/cpuinfo", "/proc/meminfo", "/proc/version", "/proc/filesystems",
}
if env.var("ANDROID_ROOT") then
	for _, dir in ipairs({ "/system", "/apex", "/vendor", "/linkerconfig", "/dev/__properties__" }) do
		SYSTEM[#SYSTEM + 1] = dir
	end
end
const DEVICES = { "/dev/null", "/dev/zero", "/dev/full" }

--- To look up a name in the network. Not all of /run, where programs keep passwords and sockets.
---@return string[]
local function getNetworkFiles()
	const files = { "/run/systemd/resolve", "/var/lib/sss/pubconf" } ---@type string[]
	files[#files + 1] = fs.realpath("/etc/resolv.conf")
	return files
end

--- Tools which may be installed below the home directory, and need more than the directory they are in.
const TOOLS = {
	"gcc", "cmake", "ninja", "make", "meson", "pkg-config", "perl", "python3", "ar", "ld", "ld.lld", "strip", "glslc",
	"glslangValidator", "glslang", "rustc", "cargo", "go", "zig",
}

--- What a build sees of the environment. All else may be a secret.
const VARIABLES = {
	"PATH", "CXX", "CFLAGS", "CPPFLAGS", "CXXFLAGS", "LDFLAGS", "PKG_CONFIG_PATH", "CMAKE_PREFIX_PATH", "CMAKE_GENERATOR",
	"LANG", "LC_ALL", "LC_CTYPE", "TERM", "TZ", "CI", "NO_COLOR", "SOURCE_DATE_EPOCH", "SDKROOT", "DEVELOPER_DIR", "RUSTUP_HOME",
	"MACOSX_DEPLOYMENT_TARGET", "IPHONEOS_DEPLOYMENT_TARGET", "JAVA_HOME", "VULKAN_SDK", "NIX_CFLAGS_COMPILE", "NIX_LDFLAGS",
	"LDE_ANDROID_NDK", "ANDROID_NDK_HOME", "ANDROID_NDK_ROOT", "LDE_ANDROID_SDK", "ANDROID_HOME", "ANDROID_SDK_ROOT",
	"SystemRoot", "SystemDrive", "windir", "ComSpec", "PATHEXT", "OS", "NUMBER_OF_PROCESSORS", "PROCESSOR_ARCHITECTURE",
	"ProgramFiles", "ProgramFiles(x86)", "ProgramData", "CommonProgramFiles", "INCLUDE", "LIB", "LIBPATH",
	"VCINSTALLDIR", "VCToolsInstallDir", "WindowsSdkDir", "WindowsSDKVersion", "UniversalCRTSdkDir", "UCRTVersion",
}

-- Termux has no /usr. It changes the paths in scripts with a library that is loaded into every program.
if env.var("ANDROID_ROOT") then
	for _, name in ipairs({ "PREFIX", "LD_PRELOAD", "ANDROID_ROOT", "ANDROID_DATA" }) do VARIABLES[#VARIABLES + 1] = name end
end

--- Variables which name a directory that is needed as well.
const DIRECTORIES = {
	"SDKROOT", "DEVELOPER_DIR", "JAVA_HOME", "VULKAN_SDK", "LDE_ANDROID_NDK", "ANDROID_NDK_HOME", "ANDROID_NDK_ROOT",
	"LDE_ANDROID_SDK", "ANDROID_HOME", "ANDROID_SDK_ROOT", "RUSTUP_HOME",
}

const isHarmless = {} ---@type table<string, true>
for _, name in ipairs(VARIABLES) do isHarmless[name] = true end

--- Whether any build may see it.
---@param name string
---@return boolean
function confinement.isHarmless(name) return isHarmless[name] == true or name == "CC" end

---@return string?
local function getHome()
	const home = env.var("HOME") or env.var("USERPROFILE")
	return home and home ~= "" and fs.realpath(home) or nil
end

--- A directory which has the home of the user in it, or is it, is never opened as a whole. Neither is that of lde: it has
--- the token for GitHub, and may be in PATH.
---@param dir string
---@param home string?
---@return boolean
local function isTooMuch(dir, home)
	if dir == path.dirname(dir) then return true end
	const privates = {} ---@type string[]
	privates[#privates + 1] = home
	privates[#privates + 1] = fs.realpath(dirs.getUserDir())
	-- LDE_HOME may be another one.
	privates[#privates + 1] = home and path.join(home, ".lde") or nil
	for _, private in ipairs(privates) do
		if (private .. path.separator):sub(1, #dir + 1) == dir .. path.separator then return true end
	end
	return false
end

--- What an installation consists of.
const PARTS = { "bin", "include", "lib", "lib64", "libexec", "share" }

--- Termux has all of its programs in one, together with the temporary files of everybody.
const termux = env.var("ANDROID_ROOT") and env.var("PREFIX") or nil
if termux then
	for _, part in ipairs({ "etc", "opt", unpack(PARTS) }) do SYSTEM[#SYSTEM + 1] = path.join(termux, part) end
end

--- Adds a program, with the installation it belongs to: `prefix/bin/cmake` needs `prefix/share`. A hidden directory of the
--- user, like ~/.cargo or ~/.local, has more than programs: tokens, and what applications keep.
---@param into string[]
---@param program string
---@param home string?
local function addProgram(into, program, home)
	const real = fs.realpath(program)
	if not real then return end
	const dir = path.dirname(real)
	const prefix = path.basename(dir) == "bin" and path.dirname(dir) or dir
	if termux and prefix == fs.realpath(termux) then return end
	if path.dirname(prefix) == home and path.basename(prefix):sub(1, 1) == "." then
		for _, part in ipairs(PARTS) do
			const isData = part == "share" and path.basename(prefix) == ".local"
			if not isData and fs.isdir(path.join(prefix, part)) then into[#into + 1] = path.join(prefix, part) end
		end
		return
	end
	into[#into + 1] = not isTooMuch(prefix, home) and prefix or not isTooMuch(dir, home) and dir or real
end

---@return string[]
local function getToolPaths()
	const found, home = {}, getHome() ---@type string[], string?
	const places = {} ---@type string[]
	for dir in (env.var("PATH") or ""):gmatch(jit.os == "Windows" and "[^;]+" or "[^:]+") do
		const real = path.isAbsolute(dir) and fs.realpath(dir)
		if real and not isTooMuch(real, home) then
			found[#found + 1] = real
			places[#places + 1] = dir
		end
	end
	const programs = { toolchain.getCCBin(), unpack(TOOLS) } ---@type string[]
	for _, program in ipairs(programs) do
		if path.isAbsolute(program) then
			addProgram(found, program, home)
		else
			for _, dir in ipairs(places) do
				const file = path.join(dir, program)
				if fs.exists(file) then
					addProgram(found, file, home)
					break
				end
			end
		end
	end
	for _, name in ipairs(DIRECTORIES) do
		const dir = env.var(name)
		if dir and path.isAbsolute(dir) and not isTooMuch(fs.realpath(dir) or dir, home) then found[#found + 1] = dir end
	end
	return found
end

--- With the tools of lde on Windows: CMake looks for some of them by their name, like dlltool.
---@return string
local function getSearchPath()
	const searchPath = getToolSearchPath()
	return jit.os == "Windows" and searchPath .. ";" .. path.join(dirs.getMingwDir(), "bin") or searchPath
end

---@class lde.build.Confined
---@field packageDir string
---@field outDir string
---@field cacheDir string
---@field temporaryDir string
---@field executable string # The lde which locks in, and runs `build:lua`.
---@field readable string[] # Of other packages.
---@field modulesDir string
---@field isOwn boolean # Whether the user works on this package, so that it may read all of the project.

--- For the compilers and commands of a build.
---@param confined lde.build.Confined
---@param variables table<string, string> # Set by lde.
---@return lde.sandbox.Policy
function confinement.forTools(confined, variables)
	const write, read = { confined.outDir, confined.cacheDir, confined.temporaryDir }, {} ---@type string[], string[]
	for _, file in ipairs(DEVICES) do write[#write + 1] = file end
	const userDir = dirs.getUserDir()
	const shared = getToolPaths()
	for _, dir in ipairs({ path.join(userDir, "luajit"), dirs.getMingwDir(), dirs.getWasmDir() }) do shared[#shared + 1] = dir end
	for _, list in ipairs({ { confined.packageDir, confined.executable }, confined.readable, SYSTEM, getNetworkFiles(), shared }) do
		for _, file in ipairs(list) do read[#read + 1] = file end
	end

	const visible = {} ---@type table<string, string>
	for _, name in ipairs(VARIABLES) do visible[name] = env.var(name) end
	visible.PATH, visible.SDKROOT = getSearchPath(), apple.getSdk()
	for name, value in pairs(variables) do visible[name] = value end
	-- It finds the compilers of Rust by the home directory, and that is another one now.
	const home = getHome()
	const rustup = not visible.RUSTUP_HOME and home and path.join(home, ".rustup")
	if rustup and fs.isdir(rustup) then
		visible.RUSTUP_HOME = rustup
		read[#read + 1] = rustup
	end
	-- Programs keep what they want there, and find nothing of the user.
	for _, name in ipairs({ "HOME", "USERPROFILE", "APPDATA", "LOCALAPPDATA", "TMPDIR", "TEMP", "TMP" }) do
		visible[name] = confined.temporaryDir
	end
	return {
		write = write, read = read, shared = shared, variables = visible,
		project = fs.realpath(confined.modulesDir) or confined.modulesDir, readsProject = confined.isOwn,
	}
end

---@param link string
---@param tools lde.sandbox.Policy
---@return boolean
local function leadsOut(link, tools)
	const real = fs.realpath(link)
	if not real then return false end
	for _, list in ipairs({ tools.write, tools.read }) do
		for _, root in ipairs(list) do
			const place = fs.realpath(root)
			if place and (real == place or real:sub(1, #place + 1) == place .. path.separator) then return false end
		end
	end
	return true
end

--- A link which leads to something a build may not see: the directory itself, or one in it. lde would follow it, and is
--- not locked in everywhere, so that file could become a part of a program.
---@param dir string
---@param tools lde.sandbox.Policy
---@return string?
function confinement.findEscape(dir, tools)
	if fs.islink(dir) and leadsOut(dir, tools) then return dir end
	for entry in fs.readdir(dir) or || -> nil do
		const file = path.join(dir, entry.name)
		if fs.islink(file) then
			if leadsOut(file, tools) then return file end
		elseif entry.type == "dir" then
			const found = confinement.findEscape(file, tools)
			if found then return found end
		end
	end
	return nil
end

--- For the worker itself. It downloads files, and starts lde again for each tool.
---@param tools lde.sandbox.Policy
---@param executable string
---@param logFile string
---@return lde.sandbox.Policy
function confinement.forWorker(tools, executable, logFile)
	const read, write = { executable }, { logFile } ---@type string[], string[]
	for _, file in ipairs(tools.read) do read[#read + 1] = file end
	for _, file in ipairs(tools.write) do write[#write + 1] = file end
	return { write = write, read = read }
end

return confinement

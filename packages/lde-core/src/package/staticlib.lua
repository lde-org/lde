--- Collects native code of a package's dependency tree as linkable objects.
---
--- `lde compile` links native code into the executable instead of embedding
--- shared libraries and extracting them to the temp dir. Two producers exist:
---
---  * a build that ran with this lde writes a `.lde-static` metadata file next to
---    the shared library it also produced (builtin rockspec backend and
---    `build:cc` in lde-build). The dev path keeps its `.so`.
---  * a CMake package (curl, libgit2, libdeflate, ...) already compiled one
---    object file per source for its shared library link. Those objects are
---    recovered from `build.ninja` / `link.txt`, together with the libraries the
---    shared link used. Nothing is rebuilt.
---
--- An artifact with no recoverable objects (a prebuilt-only `.so`) stays on the
--- old embed+extract path; the caller reports it. The artifact's export table is
--- read directly (dylib-exports), so the compile needs no `nm`-style tool.

const fs = require("fs")
const path = require("path")
const process = require("process")

const lde = require("lde-core")

const dylibExports = require("lde-core.util.dylib-exports")

const staticlib = {}

--- Metadata is written next to the built artifact under this dot dir, so no
--- bundle, require or native scan ever sees it.
staticlib.META_DIR = ".lde-static"
staticlib.META_VERSION = "v1"

---@class lde.staticlib.Info
---@field objects string[] # absolute paths
---@field libs string[] # link tokens (-l..., -L..., absolute archives)
---@field libdirs string[] # -L directories

---@class lde.staticlib.Symbol
---@field name string
---@field kind "func" | "data"

---@class lde.staticlib.Artifact
---@field name string # module name, as the native scan names it
---@field path string # the shared library
---@field symbols lde.staticlib.Symbol[] # every export, sorted by name
---@field module string? # `luaopen_*` symbol when the artifact is a C module

---@class lde.staticlib.Collected
---@field objects string[] # every object file the executable links
---@field libs string[] # every library token the executable links
---@field artifacts lde.staticlib.Artifact[] # static artifacts and their exports
---@field shared { name: string, content: string }[] # artifacts that could not be static linked
---@field fellBack { name: string, reason: string }[]

---@param dir string # the build output dir the artifact lives in
---@param artifact string # artifact path relative to `dir`, e.g. "bridge.so"
---@return string
function staticlib.metaPath(dir, artifact)
	return path.join(dir, staticlib.META_DIR, (artifact:gsub("[\\/]", "_")) .. ".meta")
end

--- Serializes one artifact's static-link metadata. lde-build writes the same
--- format from the guest state (it cannot require lde-core).
---@param dir string
---@param artifact string
---@param info lde.staticlib.Info
function staticlib.writeMeta(dir, artifact, info)
	const lines = { staticlib.META_VERSION, "artifact " .. artifact }
	for _, object in ipairs(info.objects or {}) do lines[#lines + 1] = "object " .. object end
	for _, lib in ipairs(info.libs or {}) do lines[#lines + 1] = "lib " .. lib end
	for _, libdir in ipairs(info.libdirs or {}) do lines[#lines + 1] = "libdir " .. libdir end

	const metaPath = staticlib.metaPath(dir, artifact)
	fs.mkdirAll(path.dirname(metaPath))
	return fs.write(metaPath, table.concat(lines, "\n") .. "\n")
end

---@param dir string
---@param artifact string
---@return lde.staticlib.Info?
function staticlib.readMeta(dir, artifact)
	const content = fs.read(staticlib.metaPath(dir, artifact))
	if not content then return nil end

	local header = content:match("^([^\n]*)")
	if header ~= staticlib.META_VERSION then return nil end

	local info = { objects = {}, libs = {}, libdirs = {} }
	for line in content:gmatch("[^\n]+") do
		const kind, value = line:match("^(%S+) (.*)$")
		if kind == "object" then
			info.objects[#info.objects + 1] = value
		elseif kind == "lib" then
			info.libs[#info.libs + 1] = value
		elseif kind == "libdir" then
			info.libdirs[#info.libdirs + 1] = value
		end
	end
	return info
end

--- Splits a command line into tokens, honouring double quotes.
---@param line string
---@return string[]
local function splitArgs(line)
	local parts = {}
	local current, quoted = nil, false
	for i = 1, #line do
		local c = line:sub(i, i)
		if c == '"' then
			quoted = not quoted
		elseif not quoted and (c == " " or c == "\t" or c == "\r" or c == "\n") then
			if current then
				parts[#parts + 1] = current
				current = nil
			end
		else
			current = (current or "") .. c
		end
	end
	if current then parts[#parts + 1] = current end
	return parts
end

---@param token string
local function isObjectToken(token)
	return token:match("%.o$") ~= nil or token:match("%.obj$") ~= nil
end

--- Whether a link token belongs in the final executable link. Keeps libraries
--- (by name or path) and link-side search dirs; drops flags that describe the
--- intermediate shared link (-shared, -soname, dependency files).
---@param token string
---@return boolean
local function isLibraryToken(token)
	if token:match("^%-l") or token:match("^%-L") then return true end
	if token == "-pthread" or token == "-static" or token == "-lm" or token == "-ldl" or token == "-lrt" then return true end
	if token:match("^%-Wl,%-framework,") or token:match("^%-Wl,%-weak_framework,") then return true end
	if token:match("%.a$") or token:match("%.lib$") or token:match("%.dylib$") then return true end
	if token:match("%.so%.?%d*$") then return true end
	if token:match("%.dll%.a$") then return true end
	return false
end

--- Folds `-framework X` / `-weak_framework X` into one linker token; sea passes
--- every lib as a single argv value, so a split pair would reach the linker
--- differently through argv and response files.
---@param tokens string[]
---@param onToken fun(token: string)
local function forEachLinkToken(tokens, onToken)
	local i = 1
	while i <= #tokens do
		const token = tokens[i]
		if token == "-framework" or token == "-weak_framework" then
			const name = tokens[i + 1]
			if name and not name:find("$<", 1, true) then
				onToken("-Wl," .. token .. "," .. name)
			end
			i = i + 2
		else
			if not token:find("$<", 1, true) then onToken(token) end
			i = i + 1
		end
	end
end

---@param buildDir string
---@param token string
local function resolveLinkArg(buildDir, token)
	if token:sub(1, 1) == "-" then return token end
	return path.isAbsolute(token) and token or path.join(buildDir, token)
end

---@param dir string
---@param token string
local function existsIn(dir, token)
	return fs.exists(path.isAbsolute(token) and token or path.join(dir, token))
end

---@type table<number, string>
local ELF_MACHINE_ARCH = {
	[3] = "x86", [20] = "ppc", [21] = "ppc64", [40] = "arm",
	[62] = "x86_64", [183] = "aarch64", [243] = "riscv",
}

---@type table<number, string>
local MACHO_CPU_ARCH = {
	[7] = "x86", [12] = "arm", [18] = "ppc",
	[0x01000007] = "x86_64", [0x0100000C] = "aarch64",
	[0x01000012] = "ppc64", [0x0200000C] = "arm64_32",
}

---@type table<number, string>
local COFF_MACHINE_ARCH = {
	[0x14c] = "x86", [0x1c0] = "arm", [0x1c4] = "arm",
	[0x8664] = "x86_64", [0xaa64] = "aarch64", [0x200] = "ia64",
}

--- Target arch names and object headers spell the same machine differently
--- ("x86-64" in sea targets, "x86_64" in ELF); compare one spelling.
---@param arch string
local function archName(arch)
	if arch == "x86-64" or arch == "x86_64" or arch == "amd64" then return "x86_64" end
	if arch == "arm64" then return "aarch64" end
	return arch
end

---@param bytes string
---@param at integer
---@param isBigEndian boolean
---@return number?
local function readU16(bytes, at, isBigEndian)
	local lo, hi = bytes:byte(at, at + 1)
	if not lo or not hi then return nil end
	return isBigEndian and (lo * 256 + hi) or (lo + hi * 256)
end

---@param bytes string
---@param at integer
---@param isBigEndian boolean
---@return number?
local function readU32(bytes, at, isBigEndian)
	local a, b, c, d = bytes:byte(at, at + 3)
	if not a or not b or not c or not d then return nil end
	if isBigEndian then return ((a * 256 + b) * 256 + c) * 256 + d end
	return a + b * 256 + c * 65536 + d * 16777216
end

---@param header string
---@param at integer
---@param isBigEndian boolean
local function machOArch(header, at, isBigEndian)
	const cpuType = readU32(header, at, isBigEndian)
	if not cpuType then return nil end
	return MACHO_CPU_ARCH[cpuType] or ("Mach-O cputype " .. cpuType)
end

--- Reads only the object header, not the whole object: sidecars and CMake trees
--- can hold thousands of objects.
---@param object string
local function objectArch(object)
	local handle = io.open(object, "rb")
	if not handle then return nil end
	local header = handle:read(20) or ""
	handle:close()
	if header:sub(1, 4) == "\127ELF" then
		if #header < 20 then return nil end
		const endianMark = header:byte(6)
		if endianMark ~= 1 and endianMark ~= 2 then return nil end
		const machine = readU16(header, 19, endianMark == 2)
		if not machine then return nil end
		return ELF_MACHINE_ARCH[machine] or ("ELF machine " .. machine)
	end
	if header:sub(1, 8) == "!<arch>\n" or header:sub(1, 8) == "!<thin>\n" then
		-- Archives hold many members; skipping them keeps this a header read.
		return nil
	end

	local b1, b2, b3, b4 = header:byte(1, 4)
	if b1 and b2 and b3 and b4 then
		if (b1 == 0xCE or b1 == 0xCF) and b2 == 0xFA and b3 == 0xED and b4 == 0xFE then
			return machOArch(header, 5, false)
		end
		if b1 == 0xFE and b2 == 0xED and b3 == 0xFA and (b4 == 0xCE or b4 == 0xCF) then
			return machOArch(header, 5, true)
		end
		if b1 == 0xCA and b2 == 0xFE and b3 == 0xBA and (b4 == 0xBE or b4 == 0xBF) then
			return machOArch(header, 9, true)
		end
		if b1 == 0xBE and b2 == 0xBA and b3 == 0xFE and b4 == 0xCA then
			return machOArch(header, 9, false)
		end
	end

	const machine = readU16(header, 1, false)
	if machine then return COFF_MACHINE_ARCH[machine] end
	return nil
end

---@return string
local function targetArchitecture()
	const target = lde.global.getTarget()
	if target then return archName(target.arch) end
	const host = require("sea.target").getHostTarget(lde.global.getCCBin())
	return archName(host.arch)
end

--- Recovers the object files and link libraries a CMake build used to link the
--- shared library at `soBase`.
---@param pkgDir string
---@param soBase string
local function fromCmake(pkgDir, soBase)
	const stem = soBase:gsub("%.so%.?%d*$", ""):gsub("%.dylib$", ""):gsub("%.dll$", "")
	---@param name string
	---@return boolean
	local function matches(name)
		if name == soBase or name:sub(1, #soBase + 1) == soBase .. "." then return true end
		-- A Mac puts the version before the extension: the edge that links libcurl.dylib
		-- is named libcurl.4.8.0.dylib, and libcurl.dylib is only a symlink to it.
		if soBase:match("%.dylib$") and name:sub(1, #stem + 1) == stem .. "."
			and name:match("^[%d.]+%.dylib$", #stem + 2) then
			return true
		end
		-- MinGW names a CMake DLL `libfoo.dll`, the installed module `foo.dll`
		-- (or the other way around); compare with the prefix dropped.
		if soBase:match("%.dll$") and stem ~= "" then
			const expected = stem:gsub("^lib", "")
			if (name:gsub("%.dll$", ""):gsub("^lib", "")) == expected then return true end
		end
		return false
	end

	-- Candidate build dirs: CMakeCache.txt at up to two levels below the package
	-- target dir (curl/build, libgit2/build, ...).
	---@type string[]
	const buildDirs = {}
	const cache = path.join(pkgDir, "CMakeCache.txt")
	if fs.exists(cache) then buildDirs[#buildDirs + 1] = pkgDir end
	for entry in fs.readdir(pkgDir) do
		if entry.type == "dir" then
			const sub = path.join(pkgDir, entry.name)
			if fs.exists(path.join(sub, "CMakeCache.txt")) then
				buildDirs[#buildDirs + 1] = sub
			end
			for inner in fs.readdir(sub) do
				const deep = path.join(sub, inner.name)
				if inner.type == "dir" and fs.exists(path.join(deep, "CMakeCache.txt")) then
					buildDirs[#buildDirs + 1] = deep
				end
			end
		end
	end

	for _, buildDir in ipairs(buildDirs) do
		const ninja = path.join(buildDir, "build.ninja")
		if fs.exists(ninja) then
			-- `build <outputs>: <rule> <objects...>` followed by its variables.
			-- A library has several edges (the real link and symlinks to it); the
			-- one with objects is the answer.
			local inBlock, edgeObjects, edgeLibs = false, {}, {}
			---@type { objects: string[], libs: string[] }?
			local best = nil

			const ninjaText = fs.read(ninja)
			local function commit()
				if inBlock and #edgeObjects > 0 then
					best = { objects = edgeObjects, libs = edgeLibs }
				end
			end

			for line in (ninjaText or ""):gmatch("[^\r\n]+") do
				const outputs, rest = line:match("^build (.-):%s*(.*)$")
				if outputs and rest then
					commit()
					inBlock, edgeObjects, edgeLibs = false, {}, {}
					const rule, inputs = rest:match("^(%S+)%s+(.*)$")
					const first = outputs:match("^([^ ]+)")
					if rule and inputs and first and matches(first:match("[^/\\]+$") or first) then
						inBlock = true
						for token in inputs:gmatch("%S+") do
							-- Only objects: other inputs of the edge are the library's
							-- own symlinks/SONAME files, not dependencies.
							if isObjectToken(token) and existsIn(buildDir, token) then
								edgeObjects[#edgeObjects + 1] = path.join(buildDir, token)
							end
						end
					end
					elseif inBlock then
						const libLine = line:match("^%s*LINK_LIBRARIES%s*=%s*(.*)$")
						if libLine then
							forEachLinkToken(splitArgs(libLine), function(token)
								if isLibraryToken(token) then
									edgeLibs[#edgeLibs + 1] = token
								end
							end)
						elseif line:match("^%S") then
						commit()
						inBlock = false
					end
				end
			end
			commit()
			if best then return best end
		end

		-- Makefile generator: the target's link.txt holds the whole link line.
		for linkTxt in fs.scan(buildDir, "**/link.txt") do
			const full = path.join(buildDir, linkTxt)
			const content = fs.read(full) or ""
			if content:find(soBase, 1, true) or content:find(stem .. ".", 1, true) then
				local objects, libs = {}, {}
				forEachLinkToken(splitArgs(content:gsub("\n", " ")), function(token)
					if isObjectToken(token) and existsIn(buildDir, token) then
						objects[#objects + 1] = path.join(buildDir, token)
					elseif isLibraryToken(token) then
						libs[#libs + 1] = resolveLinkArg(buildDir, token)
					end
				end)
				if #objects > 0 then return { objects = objects, libs = libs } end
			end
		end
	end
	return nil
end

--- Compiles the C source beside a shared library that `build:cc` produced but
--- whose object sidecar is missing (a build from an older lde). Only a source
--- whose stem matches the library is used, so unrelated files cannot leak in.
---@param dir string
---@param soBase string
---@param outDir string
---@param targetFlag string?
---@return lde.staticlib.Info?
local function fromSiblingSource(dir, soBase, outDir, targetFlag)
	const stem = soBase:gsub("%.so%.?%d*$", ""):gsub("%.dylib$", ""):gsub("%.dll$", "")
	---@type string[]
	const sources = {}
	for entry in fs.readdir(dir) do
		if entry.type == "file" then
			const srcStem = entry.name:gsub("%.c$", "")
			if (entry.name:match("%.c$") or entry.name:match("%.S$")) and (srcStem == stem or stem == "" or srcStem == "bridge") then
				sources[#sources + 1] = path.join(dir, entry.name)
			end
		end
	end
	if #sources == 0 then return nil end

	const cc = lde.global.getCCBin()
	const ljInclude = path.join(require("sea.target").getLuajitPath(cc, lde.global.getTarget()), "include")
	const objDir = path.join(outDir, staticlib.META_DIR, "obj", (soBase:gsub("[^%w]", "_")))
	fs.mkdirAll(objDir)

	local objects = {}
	for _, source in ipairs(sources) do
		const object = path.join(objDir, (path.basename(source):gsub("%.[cS]$", ".o")))
		const args = {}
		if targetFlag then args[#args + 1] = targetFlag end
		args[#args + 1] = "-c"
		if jit.os ~= "Windows" then args[#args + 1] = "-fPIC" end
		args[#args + 1] = "-O2"
		args[#args + 1] = "-I" .. dir
		args[#args + 1] = "-I" .. ljInclude
		args[#args + 1] = source
		args[#args + 1] = "-o"
		args[#args + 1] = object
		const code, _, stderr = process.exec(cc, args)
		if code ~= 0 then
			lde.error.raise("Failed to compile " .. source .. " for static linking: " .. (stderr or "unknown error"))
		end
		objects[#objects + 1] = object
	end
	return { objects = objects, libs = {}, libdirs = {} }
end

---@param list string[]
---@param seen table<string, boolean>
---@param value string
local function addUnique(list, seen, value)
	if not seen[value] then
		seen[value] = true
		list[#list + 1] = value
	end
end

--- Collects everything `lde compile` needs to link native code statically.
---@param package lde.Package
---@param files lde.nativeext.File[] # already filtered for feature flags
---@return lde.staticlib.Collected
function staticlib.collect(package, files)
	const outDir = package:getModulesDir()
	const targetFlag = lde.global.getTargetFlag()
	const wantedArch = targetArchitecture()

	const collected = {
		objects = {},
		libs = {},
		artifacts = {},
		shared = {},
		fellBack = {},
	}
	const seenObjects, seenLibs, seenLibdirs = {}, {}, {}

	for _, file in ipairs(files) do
		const dir = path.dirname(file.path)
		const artifact = path.basename(file.path)

		local info = staticlib.readMeta(dir, artifact)
		local reason
		if not info then
			const cmake = fromCmake(dir, artifact)
			if cmake then
				info = { objects = cmake.objects, libs = cmake.libs, libdirs = {} }
			else
				const built = fromSiblingSource(dir, artifact, outDir, targetFlag)
				if built then
					info = built
				else
					reason = "no object files or C sources are available for " .. file.path
				end
			end
		end

		---@type string[]
		const objects = {}
		local isUsable = info ~= nil
		if info and #info.objects == 0 then isUsable = false end
		if isUsable then
			for _, object in ipairs(info.objects) do
				const abs = path.isAbsolute(object) and object or path.join(dir, object)
				if not fs.exists(abs) then
					isUsable = false
					reason = "object file is missing: " .. abs
					break
				end
				const builtArch = objectArch(abs)
				if builtArch and builtArch ~= wantedArch then
					isUsable = false
					reason = "objects were built for " .. builtArch .. ", not " .. wantedArch
					break
				end
				objects[#objects + 1] = abs
			end
		end

		-- The dev shared library is the artifact being replaced; its export
		-- table names what the executable must expose, and the luaopen_* entry
		-- decides whether it is a C module or an FFI library.
		local exports
		if isUsable then
			local err
			exports, err = dylibExports.exports(file.path)
			if not exports then
				isUsable = false
				reason = "cannot read exports of " .. file.path .. ": " .. (err or "unknown error")
			end
		end

		if not isUsable or not info then
			const content = fs.read(file.path)
			if not content then
				lde.error.raise("Could not read file: " .. file.path)
			end ---@cast content -nil
			collected.shared[#collected.shared + 1] = { name = file.name, content = content }
			collected.fellBack[#collected.fellBack + 1] = { name = file.name, reason = reason or "no objects" }
		else ---@cast exports -nil
			for _, object in ipairs(objects) do addUnique(collected.objects, seenObjects, object) end
			for _, lib in ipairs(info.libs or {}) do
				-- The dev library's link carried the fork's import stub, which reaches lua_*
				-- through lde_sym from a separate image. Linked into the executable it would
				-- define the LuaJIT API a second time beside libluajit.a: PE links fail on the
				-- duplicates, and ELF and Mach-O only escape them by link order.
				if path.basename(lib) ~= "liblde_stub.a" then addUnique(collected.libs, seenLibs, lib) end
			end
			for _, libdir in ipairs(info.libdirs or {}) do
				if not seenLibdirs[libdir] then
					seenLibdirs[libdir] = true
					collected.libs[#collected.libs + 1] = "-L" .. libdir
				end
			end

			---@type lde.staticlib.Symbol[]
			const symbols = {}
			for name, kind in pairs(exports) do
				symbols[#symbols + 1] = { name = name, kind = kind }
			end
			table.sort(symbols, function(a, b) return a.name < b.name end)

			const canonical = "luaopen_" .. file.name:gsub("[%.-]", "_")
			collected.artifacts[#collected.artifacts + 1] = {
				name = file.name,
				path = file.path,
				symbols = symbols,
				module = exports[canonical] ~= nil and canonical or nil,
			}
		end
	end

	-- iOS and the web cannot load code at run time: an artifact lde cannot link into the
	-- executable has no way to reach the app, and shipping a .dylib would only
	-- fail at load. Fail the build naming the package and the artifact instead of
	-- falling back to extract-and-dlopen (which cannot work there).
	local buildTarget = lde.global.getTarget()
	if buildTarget and (buildTarget.ios or buildTarget.kind == "web") and #collected.fellBack > 0 then
		const details = {}
		for _, fallback in ipairs(collected.fellBack) do
			details[#details + 1] = "'" .. fallback.name .. "' (" .. fallback.reason .. ")"
		end
		lde.error.raise("Cannot build '" .. package:getName() .. "' for " .. buildTarget.name
			.. ": " .. (buildTarget.ios and "iOS forbids loading code" or "a web app cannot load native code")
			.. " at run time, so every native library must be statically linked, "
			.. "but no linkable objects were found for " .. table.concat(details, ", "))
	end

	return collected
end

return staticlib

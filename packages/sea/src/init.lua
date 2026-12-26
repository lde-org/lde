--- sea: bundle Lua source or LuaJIT bytecode into a self-contained native
--- executable. Target/triple resolution lives in sea.target, the C launcher
--- source in sea.emit; this facade re-exports both so `sea.<fn>` stays one API.

const uniqueSuffix = require("util.system").uniqueSuffix
const process = require("process")
local path = require("path")
local env = require("env")
const fs = require("fs")
const jit = require("jit")

const seaTarget = require("sea.target")
const emit = require("sea.emit")
const glue = require("sea.glue")

const sea = {}
package.loaded[(...)] = sea

--- Native code linked into the executable instead of embedded and extracted.
---@class sea.StaticLink
---@field objects string[] # object files named on the link line (always included)
---@field libs string[] # libraries the native code needs (-l..., paths)
---@field artifacts sea.emit.Artifact[] # static artifacts: all exports registered, luaopen_* preloaded when present

---@class sea.CompileOptions
---@field staticLink sea.StaticLink?

sea.targets = seaTarget.targets
sea.getTarget = seaTarget.getTarget
sea.getHostTarget = seaTarget.getHostTarget
sea.isHostTarget = seaTarget.isHostTarget
sea.getTriple = seaTarget.getTriple
sea.getLuajitCacheDir = seaTarget.getLuajitCacheDir
sea.getLuajitPath = seaTarget.getLuajitPath
sea.getIOSSdk = seaTarget.getIOSSdk
sea.getIOSClang = seaTarget.getIOSClang
sea.getIOSSysroot = seaTarget.getIOSSysroot

--- Compile a package to an Android APK. Kept lazy so the host build path does
--- not load the APK toolchain until an APK target asks for it.
---@param main string
---@param source string
---@param compiler string
---@param targetName string
---@param opts table?
---@return string
function sea.compileAPK(main, source, compiler, targetName, opts)
	return require("sea.android").compileAPK(main, source, compiler, targetName, opts)
end

--- Compile a package to a signed iOS .app bundle. Kept lazy like compileAPK so
--- the host build path never loads the plist writer or the app glue.
---@param main string
---@param source string
---@param compiler string
---@param targetName string
---@param opts table?
---@return string
function sea.compileApp(main, source, compiler, targetName, opts)
	return require("sea.ios").compileApp(main, source, compiler, targetName, opts)
end

--- Build the static files of a web app. Kept lazy like compileAPK.
---@param source { name: string, modules: sea.web.Module[] }
---@param compiler string?
---@param opts sea.web.Options
---@return string
function sea.compileWeb(source, compiler, opts)
	return require("sea.web").compileWeb(source, compiler, opts)
end

---@param compiler string
local function isClang(compiler)
	local _, out = process.exec(compiler, { "--version" })
	return out ~= nil and out:find("clang", 1, true) ~= nil
end

--- Extra link flags for a cross compile so a plain clang can link the target
--- without gcc's runtime:
---
---  * `-fuse-ld=lld` — lld links any target (PE/COFF included) without needing
---    target-specific binutils on PATH (clang otherwise falls back to the host
---    linker). Only added when lld is actually available.
---  * `--rtlib=compiler-rt --unwindlib=none` — clang's default runtime is
---    gcc's libgcc (`-lgcc`/`-lgcc_eh`), which fails unless the target's gcc
---    runtime is installed AND detected ("cannot find -lgcc"). Use clang's own
---    runtime instead, when the target's builtins archive exists.
---
---@param compiler string
---@param target sea.Target
local function crossLinkArgs(compiler, target)
	const extra = {}
	local _, lldOut = process.exec("ld.lld", { "--version" })
	if lldOut and lldOut ~= "" then
		extra[#extra + 1] = "-fuse-ld=lld"
	end

	local _, builtins = process.exec(compiler, {
		"--target=" .. target.triple,
		"--rtlib=compiler-rt",
		"-print-libgcc-file-name",
	})
	if builtins and builtins ~= "" then
		local path = builtins:gsub("%s+$", "")
		if fs.exists(path) then
			extra[#extra + 1] = "--rtlib=compiler-rt"
			extra[#extra + 1] = "--unwindlib=none"
		end
	end

	return extra
end

---@param main string
---@param source string|{ name: string, modules: { name: string, code: string }[] }
---@param sharedLibs { name: string, content: string }[]?
---@param compiler string?
---@param targetName string?
---@param exports sea.Export[]? # non-nil: link a shared library exporting these instead of an executable
---@param opts sea.CompileOptions? # staticLink: native objects/libs linked into the image instead of embedded
local function build(main, source, sharedLibs, compiler, targetName, exports, opts)
	-- Private to this process: a fixed name means two concurrent compiles (parallel
	-- test shards, two terminals) link into the same file, and the loser's caller
	-- picks up the winner's binary.
	local outPath = path.join(env.tmpdir(),
		"sea.out-" .. uniqueSuffix())
	sharedLibs = sharedLibs or {}
	local compiler = compiler or env.var("SEA_CC") or "gcc"
	const isShared = exports ~= nil

	-- Resolve the compile target. A --target matching the host is a native
	-- build: same LuaJIT dist, same flags, no -target flag.
	local target
	if targetName then
		const resolved, terr = seaTarget.getTarget(targetName)
		if not resolved then
			error(terr or ("Unknown compile target '" .. targetName .. "'"))
		end ---@cast resolved -nil
		target = resolved
		if seaTarget.isHostTarget(target) then
			target = nil
		end
	end

	-- Cross compilation goes through clang's -target; a bare gcc can't do it.
	-- The normal pipeline resolves a clang via lde.global.getCCBin(); this is a
	-- backstop for direct sea.compile callers.
	if target and target.ios then
		if jit.os ~= "OSX" then
			error("iOS builds require macOS with Xcode (xcrun), but the host is " .. jit.os
				.. ". Compile iOS targets on a macOS runner.", 0)
		end
		-- iOS forbids loading code at run time: a shared library could never be
		-- loaded by the app it was built for.
		if isShared then
			error("Cannot build a shared library for '" .. target.name
				.. "': iOS forbids loading code at run time; link native code statically into the executable instead.", 0)
		end
	end

	if target and not isClang(compiler) then
		error("Cross-compiling to '" .. target.name .. "' requires clang, but the resolved compiler is '"
			.. compiler .. "'. Install clang, or set SEA_CC to a clang with a sysroot for '" .. target.triple .. "'.")
	end

	-- The platform this binary runs on: the target's when cross-compiling,
	-- the host's otherwise. Drives lib naming, the ffi shim, and link flags.
	local platform = target?.platform
		or (jit.os == "Windows" and "windows" or jit.os == "OSX" and "macos" or jit.os == "BSD" and "freebsd" or "linux")
	local code = exports ? glue.buildSource(main, source, sharedLibs, platform, exports)
		: emit.buildSource(main, source, sharedLibs, platform, opts?.staticLink)

	local ljPath = seaTarget.getLuajitPath(compiler, target)
	local includePath = path.join(ljPath, "include")
	local libPath = path.join(ljPath, "lib")

	-- The launcher registers the symbol registry (and points LuaJIT's ffi.C
	-- hook at it) before the first lua_State; without liblde.a the link would
	-- fail on lde_sym. Fail here naming the dist that needs rebuilding instead
	-- of surfacing a linker error.
	local ldeLib = path.join(libPath, "liblde.a")
	if not fs.exists(ldeLib) then
		error("LuaJIT dist " .. ljPath .. " has no lib/liblde.a; rebuild it from the fork's lde directory")
	end

	local args = {
		"-I" .. includePath,
		"-xc", "-",
		"-o", outPath,
		"-xnone",
	}

	if isShared then
		args[#args + 1] = "-shared"
		-- The glue runs on every exported call; the launcher is cold code and stays unoptimized.
		args[#args + 1] = "-O2"
		-- clang rejects -fPIC for Windows targets, where DLL code is position independent anyway.
		if platform ~= "windows" then args[#args + 1] = "-fPIC" end
	end

	-- Cross compilation: clang targets a foreign platform via -target. The
	-- target's LuaJIT headers/libs come from the downloaded dist; the compiler
	-- (resolved by lde.global.getCCBin) supplies the rest of the toolchain.
	if target then
		if target.ios then
			-- Xcode's clang driver takes the triple and SDK sysroot directly (ld64
			-- comes with the toolchain, so the lld/compiler-rt dance for the gcc/libgcc
			-- platforms does not apply here).
			args[#args + 1] = "-target"
			args[#args + 1] = target.triple
			args[#args + 1] = "-isysroot"
			args[#args + 1] = seaTarget.getIOSSysroot(target)
		else
			args[#args + 1] = "--target=" .. target.triple
			-- Prefer lld and clang's own runtime so the link doesn't need the
			-- target's gcc (libgcc) to be installed and detected.
			for _, flag in ipairs(crossLinkArgs(compiler, target)) do
				args[#args + 1] = flag
			end
		end
	end

	-- Native code linked into the image: object files are named on the link line
	-- and always included (no archive member is left out because only Lua code
	-- refers to it), so an FFI library's symbols are present for ffi.C.
	const staticLink = opts?.staticLink
	const staticObjects = staticLink?.objects or {}
	const staticLibs = staticLink?.libs or {}

	-- CreateProcess caps a command line near 32K: a dependency with one object
	-- per source (curl, libgit2) overflows it. clang takes @file with one
	-- quoted argument per line, so the bulk moves there on Windows.
	local responseFile
	if platform == "windows" and (#staticObjects > 0 or #staticLibs > 0) then
		const size = #table.concat(args, " ") + #table.concat(staticObjects, " ")
			+ #table.concat(staticLibs, " ") + 256
		if size > 30000 then
			-- Forward slashes: response-file tokenization treats `\` as an escape.
			const lines = {}
			for _, object in ipairs(staticObjects) do
				lines[#lines + 1] = '"' .. object:gsub("\\", "/") .. '"'
			end
			for _, lib in ipairs(staticLibs) do
				lines[#lines + 1] = '"' .. lib:gsub("\\", "/") .. '"'
			end
			const path_ = outPath .. ".rsp"
			if fs.write(path_, table.concat(lines, "\n") .. "\n") then responseFile = path_ end
		end
	end
	if responseFile then
		args[#args + 1] = "@" .. responseFile
	else
		for _, object in ipairs(staticObjects) do
			args[#args + 1] = object
		end
	end

	-- The symbol registry is its own archive: the generated launcher references
	-- lde_sym, and its built-in API table references the LuaJIT API below.
	args[#args + 1] = ldeLib

	if platform == "windows" then
		-- Wrap libluajit.a in --whole-archive: link in ALL of its object
		-- files, not just the ones lde itself references. Symbols only ever
		-- called by C modules at runtime (e.g. luaJIT_profile_*) must be
		-- physically present in the binary for --export-all-symbols below to
		-- be able to export them.
		args[#args + 1] = "-Wl,--whole-archive"
		args[#args + 1] = path.join(libPath, "libluajit.a")
		args[#args + 1] = "-Wl,--no-whole-archive"
	else
		args[#args + 1] = path.join(libPath, "libluajit.a")
	end

	-- Libraries the statically linked native code itself needs (OpenSSL for
	-- curl/libgit2, a platform's system libs, ...), exactly as its shared link
	-- used them. A response file already carries them.
	if not responseFile then
		for _, lib in ipairs(staticLibs) do
			args[#args + 1] = lib
		end
	end

	if platform == "linux" then
		args[#args + 1] = "-lm"
		args[#args + 1] = "-ldl"
	elseif platform == "freebsd" then
		args[#args + 1] = "-lm" -- freebsd's dlopen is in libc
	end

	if isShared then
		-- LuaJIT's API stays exported so code inside the library (lua-sys,
		-- bundled C modules) can look up its own LuaJIT by handle. A host loads
		-- the library locally, so those names never enter the host's lookups,
		-- and -Bsymbolic keeps a host's own lua_* from overriding the
		-- library's internal calls (a GMod or Lua 5.4 host has its own Lua).
		if platform == "linux" or platform == "freebsd" then
			args[#args + 1] = "-Wl,-Bsymbolic"
		elseif platform == "windows" then
			args[#args + 1] = "-Wl,--export-all-symbols"
		end
	elseif platform == "linux" or platform == "freebsd" then
		-- The symbols this executable exports: the LuaJIT fork's registry, and
		-- the preload entry a worker thread's state uses to reach the program's
		-- bundled modules. lua-sys, dev modules and static FFI libraries resolve
		-- lde's API and their own symbols through `lde_sym`, so no
		-- lua_*/third-party name enters the process's global scope and a host
		-- Lua/curl loaded later binds to itself.
		args[#args + 1] = "-Wl,--export-dynamic-symbol=lde_sym"
		args[#args + 1] = "-Wl,--export-dynamic-symbol=lde_preload"
	elseif platform == "macos" or platform == "ios" or platform == "ios-simulator" then
		args[#args + 1] = "-Wl,-export_dynamic"
	elseif platform == "windows" then
		-- Export symbols so C code can resolve them from the process image
		-- (GetModuleHandle(NULL) + GetProcAddress), matching the
		-- --export-dynamic behavior on Linux/macOS. PE has no ELF-style global
		-- symbol scope: an imported lua_* binds to its named DLL, never to this
		-- EXE, so exporting lua_* cannot interpose on a host Lua.
		args[#args + 1] = "-Wl,--export-all-symbols"
	end
	local execEnv
	if jit.os == "Windows" and compiler ~= "gcc" then
		-- compiler is a full path into mingw/bin; ensure subtools (as.exe etc) are found
		execEnv = { PATH = path.dirname(compiler) .. ";" .. (env.var("PATH") or "") }
	end
	local code, stdout, stderr = process.exec(compiler, args, { stdin = code, env = execEnv })
	if responseFile then fs.delete(responseFile) end
	if code ~= 0 or string.find(stderr or "", "is not recognized as an internal", 1, true) then
		local err = (stderr and stderr ~= "" and stderr) or (stdout and stdout ~= "" and stdout) or ""
		-- A missing UIKit/Foundation header usually means the iOS SDK platform
		-- is not installed; say so instead of leaving a bare "file not found".
		if target?.ios and (err:find("'UIKit/", 1, true) or err:find("'Foundation/", 1, true)) then
			err = err .. "\n[sea] the iOS SDK was not found; install Xcode and its iOS platform "
				.. "(xcodebuild -downloadPlatform iOS), and check `xcrun --sdk "
				.. seaTarget.getIOSSdk(target) .. " --show-sdk-path`."
		end
		-- A clang that still links libgcc (no compiler-rt builtins for the
		-- target) fails with "cannot find -lgcc" when the target's gcc runtime
		-- isn't installed or wasn't detected — point at the missing piece.
		if target
			and (err:find("cannot find %-lgcc", 1)
				or err:find("unable to find library %-lgcc", 1)) then
			if target.platform == "freebsd" then
				err = err
					.. "\n[sea] cross-compiling to FreeBSD needs a FreeBSD sysroot (the target's base system, "
					.. "e.g. installed from base.txz): set SEA_CC to a clang wrapper that passes "
					.. "--sysroot=<sysroot> for '" .. target.triple .. "'."
			else
				err = err
					.. "\n[sea] the target's C runtime is missing: clang is linking libgcc (-lgcc), but no libgcc for '"
					.. target.triple .. "' was found. Install the target's gcc runtime (e.g. on Fedora: dnf install mingw64-gcc),"
					.. " or use a clang with compiler-rt builtins for the target (e.g. llvm-mingw)."
			end
		end
		error("Compilation failed: " .. err)
	end

	return outPath
end

---@param main string # name used as the chunk label
---@param source string|{ name: string, modules: { name: string, code: string }[] } # bundled lua: source string, LuaJIT bytecode string, or a raw bytecode table (bundlePackage { raw = true }) — raw tables are linked as a .incbin blob with lazy preload loaders
---@param sharedLibs? { name: string, content: string }[]
---@param compiler? string # path to compiler binary; defaults to SEA_CC env var, a clang on PATH, then gcc
---@param targetName? string # release target (e.g. "windows-x86-64") to cross-compile for; nil or a host-matching target = native build
---@param opts? sea.CompileOptions # staticLink: objects/libraries to link into the image (no temp extraction)
function sea.compile(main, source, sharedLibs, compiler, targetName, opts)
	return build(main, source, sharedLibs, compiler, targetName, nil, opts)
end

--- Link a shared library (.so/.dll/.dylib) whose exported C symbols call the
--- Lua functions registered under `exports` (see sea.glue). The first call to
--- any export creates the Lua state and runs `main`.
---@param main string # entry module, run on first use
---@param source string|{ name: string, modules: { name: string, code: string }[] } # see sea.compile
---@param sharedLibs { name: string, content: string }[]?
---@param exports sea.Export[]
---@param compiler string?
---@param targetName string?
function sea.compileShared(main, source, sharedLibs, exports, compiler, targetName)
	return build(main, source, sharedLibs, compiler, targetName, exports)
end

return sea

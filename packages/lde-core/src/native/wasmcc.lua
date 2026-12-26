--- The compiler for the web: a clang which only knows WebAssembly. Systems rarely have one, so lde brings it for all
--- of them.
const env = require("env")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const dirs = require("lde-core.home.dirs")

const PLATFORMS = { Linux = "linux", OSX = "macos", Windows = "windows" } ---@type table<string, string>
const ARCHITECTURES = { x64 = "x86-64", arm64 = "aarch64" } ---@type table<string, string>

const wasmcc = {}

--- Where the compiler is once `ensure` was called.
---@return string
function wasmcc.getClang()
	return path.join(dirs.getWasmDir(), "bin", jit.os == "Windows" and "clang.exe" or "clang")
end

---@return boolean
function wasmcc.isInstalled() return fs.exists(wasmcc.getClang()) end

---@param maxAge number? # In seconds, see `installToolchain`.
---@return boolean hasChanged
function wasmcc.install(maxAge)
	const platform, architecture = PLATFORMS[jit.os], ARCHITECTURES[jit.arch]
	if not platform or not architecture then
		errors.raise("lde has no WebAssembly compiler for " .. jit.os .. " on " .. jit.arch
			.. ". Set CC_web to a clang with the WebAssembly target.")
	end
	return require("lde-core.native.toolchain-download")({
		name = "toolchain-wasm-" .. platform .. "-" .. architecture,
		dir = dirs.getWasmDir(),
		marker = wasmcc.getClang(),
	}, maxAge)
end

--- Installs the compiler if CC_web names no other one.
---@return string linker
function wasmcc.ensure()
	const getLinker = require("sea").getWebLinker
	const own = env.var("CC_web")
	if own and own ~= "" then return getLinker(own) end
	wasmcc.install()
	return getLinker(wasmcc.getClang())
end

return wasmcc

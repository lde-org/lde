--- The compiler for the web: clang and wasm-ld with only the WebAssembly target.
--- Systems rarely have one, so lde brings it for every platform.

const env = require("env")
const path = require("path")

const errors = require("lde-core.base.error")
const dirs = require("lde-core.home.dirs")

const M = {}

const PLATFORMS = { Linux = "linux", OSX = "macos", Windows = "windows" }
const ARCHITECTURES = { x64 = "x86-64", arm64 = "aarch64" }

--- Where the compiler is, or will be once `ensure` has run.
---@return string
function M.getClang()
	return path.join(dirs.getWasmDir(), "bin", jit.os == "Windows" and "clang.exe" or "clang")
end

--- Installs the compiler if it is missing. An explicit SEA_CC replaces it.
---@return string linker
function M.ensure()
	const getLinker = require("sea").getWebLinker
	const override = env.var("SEA_CC")
	if override and override ~= "" then return getLinker(override) end

	const platform, arch = PLATFORMS[jit.os], ARCHITECTURES[jit.arch]
	if not platform or not arch then
		errors.raise("lde has no WebAssembly compiler for " .. jit.os .. " on " .. jit.arch
			.. ". Set SEA_CC to a clang with the WebAssembly target.")
	end
	require("lde-core.native.mingw").install({
		name = "toolchain-wasm-" .. platform .. "-" .. arch,
		dir = dirs.getWasmDir(),
		marker = M.getClang(),
	})
	return getLinker(M.getClang())
end

return M

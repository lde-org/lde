--- The compiler for Windows, which has none of its own.
const path = require("path")
const process = require("process")
const util = require("util")

const errors = require("lde-core.base.error")
const dirs = require("lde-core.home.dirs")
const ownCompiler = require("lde-core.native.own-compiler")
const installToolchain = require("lde-core.native.toolchain-download")

const ARCHITECTURES = { x64 = "x86-64", arm64 = "aarch64" } ---@type table<string, string>

const mingw = {}

--- Whether the user brings a compiler.
const hasOwnCompiler = util.lazy(function()
	const own = ownCompiler.find()
	return own ~= nil and process.exec(own, { "--version" }) == 0
end)

--- Installs it on Windows if it is missing, even if there is a `gcc` or `clang`: those often use the libraries of
--- Microsoft, and cannot link lde's LuaJIT.
---@param options { arch?: string }? # An architecture as in `jit.arch`.
function mingw.ensureMingw(options)
	if jit.os ~= "Windows" or hasOwnCompiler() then return end
	const wanted = options and options.arch or jit.arch
	const architecture = ARCHITECTURES[wanted]
	if not architecture then errors.raise("Unsupported architecture for toolchain: " .. wanted) end
	const dir = dirs.getMingwDir()
	installToolchain({ name = "toolchain-windows-" .. architecture, dir = dir, marker = path.join(dir, "bin", "gcc.exe") })
end

return mingw

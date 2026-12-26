const test = require("lde-test")

const lde = require("tests.lib.legacy")
const toolchain = require("lde-core.native.toolchain")
const dylibExports = require("lde-core.native.library-exports")
const fs = require("fs")
const env = require("env")
local path = require("path")
const process = require("process")

local tmpBase = path.join(env.tmpdir(), "lde-dylib-exports-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

--- The compiler the build paths use (SEA_CC, the bundled Windows clang, then
--- PATH), or nil when no working compiler exists.
---@return string?
local function findCompiler()
	const ok, cc = pcall(toolchain.getCCBin)
	if not ok or not cc then return nil end
	if process.exec(cc, { "--version" }) ~= 0 then return nil end
	return cc
end

const compiler = findCompiler()

test.skipIf(compiler == nil)("dylib-exports: reads exported functions and data, skips non-exports", function()
	const cc = assert(compiler) ---@cast cc -nil

	const dir = path.join(tmpBase, "dxlib")
	fs.mkdir(dir)
	fs.write(path.join(dir, "dx.c"), [[
#ifdef _WIN32
#define DX_EXPORT __declspec(dllexport)
#define DX_HIDDEN static
#else
#define DX_EXPORT
#define DX_HIDDEN __attribute__((visibility("hidden")))
#endif

DX_EXPORT int dx_func(int value) { return value + 1; }
DX_EXPORT int dx_data = 42;

static int dx_static(int value) { return value; }
DX_HIDDEN int dx_hidden(int value) { return dx_static(value); }
]])

	const extension = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
	const libPath = path.join(dir, "libdx." .. extension)
	const args = { "-shared", "-O2", "-o", libPath, path.join(dir, "dx.c") }
	if jit.os ~= "Windows" and jit.os ~= "OSX" then
		table.insert(args, 1, "-fPIC")
	end
	const code, _, stderr = process.exec(cc, args)
	test.equal(code, 0, "shared library compile failed: " .. tostring(stderr))

	const exports, err = dylibExports.exports(libPath)
	test.truthy(exports, "dylib-exports must parse " .. libPath .. ": " .. tostring(err))
	test.equal(exports.dx_func, "func", "dx_func must be a function")
	test.equal(exports.dx_data, "data", "dx_data must be data")
	test.equal(exports.dx_static, nil, "a static function must not be exported")
	test.equal(exports.dx_hidden, nil, "a hidden function must not be exported")
end)

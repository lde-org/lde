const test = require("lde-test")

const lde = require("lde-core")
const bundlePackage = require("lde-core.package.bundle")

const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")
const process = require("process")

local tmpBase = path.join(env.tmpdir(), "lde-bundle-tests")
fs.rmdir(tmpBase)
fs.mkdirAll(tmpBase)

local isWindows = jit.os == "Windows"
local nativeExt = isWindows and "dll" or (jit.os == "OSX" and "dylib" or "so")
local libFile = "libmarker." .. nativeExt

---@class BundleTestFixture
---@field app lde.Package
---@field installedLib string
---@field bundleFile string
---@field source string
---@field extracted string

---@param tag string
---@param bytes string
---@return BundleTestFixture
local function makeFixture(tag, bytes)
	local depName = "bundle-" .. tag .. "-dep"
	local depDir = path.join(tmpBase, depName)
	fs.mkdirAll(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "init.lua"), "return {}")
	fs.write(path.join(depDir, "src", libFile), bytes)
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = depName,
		version = "0.1.0",
	}))

	local appDir = path.join(tmpBase, "bundle-" .. tag .. "-app")
	fs.mkdirAll(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), 'return require("' .. depName .. '")')
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "bundle-" .. tag .. "-app",
		version = "0.1.0",
		dependencies = { [depName] = { path = "../" .. depName } },
	}))

	local app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()

	return {
		app = app,
		installedLib = path.join(app:getModulesDir(), depName, libFile),
		bundleFile = path.join(tmpBase, tag .. "-bundle.lua"),
		source = bundlePackage(app, {}) --[[@as string]],
		extracted = path.join(tmpBase, ".lde-native", depName, libFile),
	}
end

---@param source string
---@param bundleFile string
local function runBundle(source, bundleFile)
	const chunk = assert(loadstring(source, "@" .. bundleFile))
	chunk()
end

---@class BundleNativeFixture
---@field app lde.Package
---@field depName string

---@param tag string
---@return BundleNativeFixture
local function makeNativeFixture(tag)
	const depName = "bundlenative" .. tag
	const depDir = path.join(tmpBase, depName)
	fs.mkdirAll(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "marker.c"), [[
#include <stddef.h>
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
extern void lua_pushinteger(lua_State *L, ptrdiff_t n);
extern void lua_createtable(lua_State *L, int narr, int nrec);
extern void lua_setfield(lua_State *L, int idx, const char *k);
extern void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n);
#ifdef _WIN32
#define BUNDLE_EXPORT __declspec(dllexport)
#else
#define BUNDLE_EXPORT
#endif
static int answer(lua_State *L) { lua_pushinteger(L, 52); return 1; }
BUNDLE_EXPORT int ]] .. "luaopen_" .. depName .. [[_marker(lua_State *L) {
	lua_createtable(L, 0, 1);
	lua_pushcclosure(L, answer, 0);
	lua_setfield(L, -2, "answer");
	return 1;
}
]])
	fs.write(path.join(depDir, "build.lua"), [[
local build = require("lde-build")
local out = assert(os.getenv("LDE_OUTPUT_DIR"))
local ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
local args = { "-shared", "-O2", "-I", out, "-o", out .. "/marker." .. ext, out .. "/marker.c" }
if jit.os ~= "Windows" and jit.os ~= "OSX" then table.insert(args, 1, "-fPIC") end
build:cc(args)
]])
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = depName,
		version = "0.1.0",
	}))

	const appName = depName .. "app"
	const appDir = path.join(tmpBase, appName)
	fs.mkdirAll(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), 'return require("' .. depName .. '.marker")')
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = appName,
		version = "0.1.0",
		dependencies = { [depName] = { path = "../" .. depName } },
	}))

	const app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()

	return {
		app = app,
		depName = depName,
	}
end

---@param source string
---@param tag string
---@param depName string
---@return string # the extracted library
local function runNativeBundleFromElsewhere(source, tag, depName)
	const bundleDir = path.join(tmpBase, "bundle-" .. tag)
	fs.mkdirAll(bundleDir)
	const bundleFile = path.join(bundleDir, "plugin.lua")
	fs.write(bundleFile, source)

	const cwd = path.join(tmpBase, "cwd-" .. tag)
	fs.mkdirAll(cwd)
	const previousCwd = assert(env.cwd())
	assert(env.chdir(cwd))
	const ok, result = pcall(dofile, bundleFile)
	env.chdir(previousCwd)
	test.truthy(ok, tostring(result))

	const module = result --[[@as { answer: fun(): number }]]
	const extracted = path.join(bundleDir, ".lde-native", depName, "marker." .. nativeExt)
	test.truthy(fs.exists(extracted), "the native library is extracted beside the bundle")
	test.falsy(fs.exists(path.join(cwd, ".lde-native")), "nothing is extracted in the cwd")
	test.equal(module.answer(), 52, "the native library loads")
	return extracted
end

test.it("bundle: an unchanged native library is not rewritten on a second run", function()
	const fixture = makeFixture("unchanged", "marker-v1")
	runBundle(fixture.source, fixture.bundleFile)
	test.equal(fs.read(fixture.extracted), "marker-v1")

	const touched = process.exec("touch", { "-t", "200001010000", fixture.extracted })
	test.truthy(touched == 0, "could not give the extracted library an old mtime")
	const mtime = assert(fs.stat(fixture.extracted) --[[@as fs.Stat]]).modifyTime

	runBundle(fixture.source, fixture.bundleFile)
	test.equal(fs.read(fixture.extracted), "marker-v1")
	test.equal(assert(fs.stat(fixture.extracted) --[[@as fs.Stat]]).modifyTime, mtime, "the unchanged library was left alone")
	test.falsy(fs.exists(fixture.extracted .. ".tmp"), "no temp file is left behind")
end)

test.it("bundle: a changed native library is replaced atomically", function()
	const fixture = makeFixture("changed", "marker-v1")
	runBundle(fixture.source, fixture.bundleFile)
	test.equal(fs.read(fixture.extracted), "marker-v1")

	-- Keep the old inode open: an in-place rewrite would show through it, while a rename
	-- leaves the old inode's bytes intact and puts the new bytes at the path.
	local old ---@type file*
	if not isWindows then old = assert(io.open(fixture.extracted, "rb")) end

	fs.write(fixture.installedLib, "marker-v2")
	const changedSource = bundlePackage(fixture.app, {}) --[[@as string]]
	runBundle(changedSource, fixture.bundleFile)

	test.equal(fs.read(fixture.extracted), "marker-v2")
	if old ~= nil then
		test.equal(old:read("*a"), "marker-v1", "the old inode kept its bytes")
		old:close()
	end
	test.falsy(fs.exists(fixture.extracted .. ".tmp"), "no temp file is left behind")
end)

test.it("bundle: a bytecode bundle extracts beside its file from another cwd and is not rewritten", function()
	const fixture = makeNativeFixture("bytecode")
	const source = bundlePackage(fixture.app, { bytecode = true }) --[[@as string]]
	const extracted = runNativeBundleFromElsewhere(source, "bytecode", fixture.depName)

	const touched = process.exec("touch", { "-t", "200001010000", extracted })
	test.truthy(touched == 0, "could not give the extracted library an old mtime")
	const mtime = assert(fs.stat(extracted) --[[@as fs.Stat]]).modifyTime

	runNativeBundleFromElsewhere(source, "bytecode", fixture.depName)
	test.equal(assert(fs.stat(extracted) --[[@as fs.Stat]]).modifyTime, mtime, "the unchanged library was left alone")
end)

test.it("bundle: a source bundle still extracts beside its file from another cwd", function()
	const fixture = makeNativeFixture("source")
	const source = bundlePackage(fixture.app, {}) --[[@as string]]
	runNativeBundleFromElsewhere(source, "source", fixture.depName)
end)

test.it("bundle: X.lua comes before X/init.lua, as in package.path", function()
	const dir = path.join(tmpBase, "bundle-order-app")
	fs.mkdirAll(path.join(dir, "src", "thing"))
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "bundle-order-app", version = "0.1.0" }))
	fs.write(path.join(dir, "src", "thing.lua"), 'return "file"')
	fs.write(path.join(dir, "src", "thing", "init.lua"), 'return "directory"')
	fs.write(path.join(dir, "src", "init.lua"),
		'return require("bundle-order-app.thing") .. " " .. require("bundle-order-app.thing.init")')
	const app = lde.Package.open(dir) ---@cast app -nil
	app:build()
	const chunk = assert(loadstring(bundlePackage(app, {}) --[[@as string]]))
	test.equal(chunk(), "file directory")
end)

test.it("bundle: a syntax error names the file and the line", function()
	const dir = path.join(tmpBase, "bundle-syntax-app")
	fs.mkdirAll(path.join(dir, "src"))
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "bundle-syntax-app", version = "0.1.0" }))
	fs.write(path.join(dir, "src", "init.lua"), "return {}")
	fs.write(path.join(dir, "src", "bad.lua"), "local x\nx = = 1")
	const app = lde.Package.open(dir) ---@cast app -nil
	app:build()
	const ok, err = pcall(bundlePackage, app, { raw = true })
	test.equal(ok, false)
	test.includes(lde.error.message(err), path.join("src", "bad.lua") .. ":2: ")
end)

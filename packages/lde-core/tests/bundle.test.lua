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

const test = require("lde-test")

const lde = require("tests.lib.legacy")
const toolchain = require("lde-core.native.toolchain")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")

local tmpBase = path.join(env.tmpdir(), "lde-optionaldeps-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

const platforms = { "linux-dep", "windows-dep", "macos-dep", "bsd-dep" }
for _, name in ipairs(platforms) do
	local dir = path.join(tmpBase, name)
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return "' .. name .. '"')
	fs.write(path.join(dir, "lde.json"), json.encode({ name = name, version = "0.1.0" }))
end

local appDir = path.join(tmpBase, "consumer")
fs.mkdir(appDir)
fs.write(path.join(appDir, "lde.json"), json.encode({
	name = "consumer",
	version = "0.1.0",
	dependencies = {
		["linux-dep"]   = { path = "../linux-dep",   optional = true },
		["windows-dep"] = { path = "../windows-dep", optional = true },
		["macos-dep"]   = { path = "../macos-dep",   optional = true },
		["bsd-dep"]     = { path = "../bsd-dep",     optional = true },
	},
	features = {
		linux   = { "linux-dep" },
		windows = { "windows-dep" },
		macos   = { "macos-dep" },
		bsd     = { "bsd-dep" },
	}
}))

const osDep = { Linux = "linux-dep", Windows = "windows-dep", OSX = "macos-dep", BSD = "bsd-dep" }

test.it("optional deps: only the current platform dep is installed", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	app:installDependencies()

	local targetDir = app:getModulesDir()
	local expected = osDep[jit.os]

	test.truthy(fs.exists(path.join(targetDir, expected)))
	for _, name in ipairs(platforms) do
		if name ~= expected then
			test.falsy(fs.exists(path.join(targetDir, name)))
		end
	end
end)

test.it("optional deps: lockfile preserves optional flag", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	const lockfile = lde.Lockfile.open(app:getLockfilePath())
	test.truthy(lockfile) ---@cast lockfile -nil
	for _, name in ipairs(platforms) do
		const entry = lockfile:getDependency(name)
		test.truthy(entry) ---@cast entry -nil
		test.truthy(entry.optional)
	end
end)

test.it("optional deps: still respected on second install (lockfile path)", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	fs.rmdir(app:getModulesDir())
	app:installDependencies()

	local targetDir = app:getModulesDir()
	local expected = osDep[jit.os]

	test.truthy(fs.exists(path.join(targetDir, expected)))
	for _, name in ipairs(platforms) do
		if name ~= expected then
			test.falsy(fs.exists(path.join(targetDir, name)))
		end
	end
end)

-- A package in the middle of the graph gates its own optional deps the same way the
-- root does: the platform's flag is every package's, not just the one being installed.
-- This is the case that does not fail a build when it is wrong -- the other platform's
-- dependency is simply installed, and with it shipped, for a platform it cannot run on.
local middleDir = path.join(tmpBase, "middle")
fs.mkdir(middleDir)
fs.mkdir(path.join(middleDir, "src"))
fs.write(path.join(middleDir, "src", "init.lua"), 'return "middle"')
fs.write(path.join(middleDir, "lde.json"), json.encode({
	name = "middle",
	version = "0.1.0",
	dependencies = {
		["linux-dep"]   = { path = "../linux-dep",   optional = true },
		["windows-dep"] = { path = "../windows-dep", optional = true },
		["macos-dep"]   = { path = "../macos-dep",   optional = true },
		["bsd-dep"]     = { path = "../bsd-dep",     optional = true },
	},
	features = {
		linux   = { "linux-dep" },
		windows = { "windows-dep" },
		macos   = { "macos-dep" },
		bsd     = { "bsd-dep" },
	}
}))

local viaDir = path.join(tmpBase, "via")
fs.mkdir(viaDir)
fs.write(path.join(viaDir, "lde.json"), json.encode({
	name = "via",
	version = "0.1.0",
	dependencies = { middle = { path = "../middle" } },
}))

test.it("optional deps: a dependency's own optional deps are gated by its platform too", function()
	local app = lde.Package.open(viaDir) ---@cast app -nil
	app:installDependencies()

	local targetDir = app:getModulesDir()
	local expected = osDep[jit.os]

	test.truthy(fs.exists(path.join(targetDir, "middle")), "the package in the middle is installed")
	test.truthy(fs.exists(path.join(targetDir, expected)))

	for _, name in ipairs(platforms) do
		if name ~= expected then
			test.falsy(fs.exists(path.join(targetDir, name)), name .. " is not installed, as it is not this platform's")
		end
	end
end)

-- A dependency installed by an earlier install and not wanted by this one is removed from
-- target/, so it can't end up in a bundle: switching to an Android target, or dropping it from
-- lde.json. The source a path dependency links to is never touched.
const features = require("lde-core.package.features")
const sea = require("sea")

local androidDir = path.join(tmpBase, "android-dep")
fs.mkdir(androidDir)
fs.mkdir(path.join(androidDir, "src"))
fs.write(path.join(androidDir, "src", "init.lua"), 'return "android-dep"')
fs.write(path.join(androidDir, "lde.json"), json.encode({ name = "android-dep", version = "0.1.0" }))

local backendsDir = path.join(tmpBase, "backends")
fs.mkdir(backendsDir)
fs.write(path.join(backendsDir, "lde.json"), json.encode({
	name = "backends",
	version = "0.1.0",
	dependencies = {
		["linux-dep"]   = { path = "../linux-dep",   optional = true },
		["windows-dep"] = { path = "../windows-dep", optional = true },
		["macos-dep"]   = { path = "../macos-dep",   optional = true },
		["bsd-dep"]     = { path = "../bsd-dep",     optional = true },
		["android-dep"] = { path = "../android-dep", optional = true },
	},
	features = {
		linux   = { "linux-dep" },
		windows = { "windows-dep" },
		macos   = { "macos-dep" },
		bsd     = { "bsd-dep" },
		android = { "android-dep" },
	}
}))

---@param fn fun()
local function withAndroidTarget(fn)
	const target = assert(sea.getTarget("android-x86-64-apk"))
	toolchain.setTarget(target)
	features.setTarget(target)
	local ok, err = pcall(fn)
	toolchain.setTarget(nil)
	features.setTarget(nil)
	if not ok then error(err, 0) end
end

test.it("optional deps: switching to an Android target removes the desktop backend from target/", function()
	local app = lde.Package.open(backendsDir) ---@cast app -nil
	const targetDir = app:getModulesDir()
	const hostDep = osDep[jit.os]

	app:installDependencies()
	test.truthy(fs.exists(path.join(targetDir, hostDep)), "host backend installed first")

	withAndroidTarget(function() app:installDependencies() end)
	test.truthy(fs.exists(path.join(targetDir, "android-dep")), "the Android backend is installed")
	test.falsy(fs.exists(path.join(targetDir, hostDep)), "the host backend is gone from target/")
	test.truthy(fs.exists(path.join(tmpBase, hostDep, "src", "init.lua")), "its source is untouched")

	app:installDependencies()
	test.truthy(fs.exists(path.join(targetDir, hostDep)), "switching back brings it back")
	test.falsy(fs.exists(path.join(targetDir, "android-dep")))
end)

test.it("deps: a dependency removed from lde.json is removed from target/, dev deps are kept", function()
	local dir = path.join(tmpBase, "dropper")
	fs.mkdir(dir)
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "dropper",
		version = "0.1.0",
		dependencies = { ["linux-dep"] = { path = "../linux-dep" } },
		devDependencies = { ["macos-dep"] = { path = "../macos-dep" } },
	}))
	local app = lde.Package.open(dir) ---@cast app -nil
	app:installDependencies()
	app:installDevDependencies()
	test.truthy(fs.exists(path.join(app:getModulesDir(), "linux-dep")))
	test.truthy(fs.exists(path.join(app:getModulesDir(), "macos-dep")))

	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "dropper",
		version = "0.1.0",
		dependencies = { ["windows-dep"] = { path = "../windows-dep" } },
		devDependencies = { ["macos-dep"] = { path = "../macos-dep" } },
	}))
	app = lde.Package.open(dir) ---@cast app -nil
	app:installDependencies()

	test.truthy(fs.exists(path.join(app:getModulesDir(), "windows-dep")))
	test.falsy(fs.exists(path.join(app:getModulesDir(), "linux-dep")), "the dropped dependency is gone")
	test.truthy(fs.exists(path.join(app:getModulesDir(), "macos-dep")), "the dev dependency is kept")
end)

--- Packages below one directory, by name, with a file which returns their name.
---@param base string
---@param manifests table<string, table>
local function writePackages(base, manifests)
	const root = path.join(tmpBase, base)
	for name, manifest in pairs(manifests) do
		const dir = path.join(root, name)
		fs.mkdirAll(path.join(dir, "src"))
		fs.write(path.join(dir, "src", "init.lua"), 'return "' .. name .. '"')
		manifest.name, manifest.version = name, "0.1.0"
		fs.write(path.join(dir, "lde.json"), json.encode(manifest))
	end
	return root
end

test.it("deps: a directory which two packages name differently is still one after it is locked", function()
	const root = writePackages("shared-path", {
		["apps/app"] = { dependencies = { library = { path = "../../library" }, shared = { path = "../../shared" } } },
		library = { dependencies = { shared = { path = "../shared" } } },
		shared = {},
	})
	for _ = 1, 2 do
		const app = assert(lde.Package.open(path.join(root, "apps", "app")))
		app:installDependencies()
		fs.delete(path.join(app:getModulesDir(), ".installed"))
	end
	test.truthy(fs.exists(path.join(root, "apps", "app", "target", "shared")))
end)

test.it("deps: two packages asking one dependency for different features get both", function()
	const root = writePackages("shared-features", {
		app = { dependencies = { first = { path = "../first" }, second = { path = "../second" } } },
		first = { dependencies = { shared = { path = "../shared", features = { "one" } } } },
		second = { dependencies = { shared = { path = "../shared", features = { "two" } } } },
		shared = {
			dependencies = { ["dep-one"] = { path = "../dep-one", optional = true }, ["dep-two"] = { path = "../dep-two", optional = true } },
			features = { one = { "dep-one" }, two = { "dep-two" } },
		},
		["dep-one"] = {}, ["dep-two"] = { dependencies = { below = { path = "../below" } } }, below = {},
	})
	const app = assert(lde.Package.open(path.join(root, "app")))
	app:installDependencies()
	for _, name in ipairs({ "dep-one", "dep-two", "below" }) do
		test.truthy(fs.exists(path.join(app:getModulesDir(), name)), name .. " is installed")
	end
	const entry = assert(lde.Lockfile.open(app:getLockfilePath())):getDependency("shared")
	test.deepEqual(entry.features, { "one", "two" })
	test.falsy(fs.read(path.join(root, "first", "lde.json")):find("two", 1, true), "no manifest was changed")
end)

test.it("deps: one that is off here and wanted deeper down brings its own dependencies", function()
	const root = writePackages("wanted-later", {
		app = { dependencies = { extra = { path = "../extra", optional = true }, a = { path = "../a" } } },
		a = { dependencies = { b = { path = "../b" } } },
		b = { dependencies = { extra = { path = "../extra" } } },
		extra = { dependencies = { below = { path = "../below" } } },
		below = {},
	})
	const app = assert(lde.Package.open(path.join(root, "app")))
	app:installDependencies()
	test.truthy(fs.exists(path.join(app:getModulesDir(), "extra")))
	test.truthy(fs.exists(path.join(app:getModulesDir(), "below")))
end)

test.it("deps: packages which depend on each other are installed", function()
	const root = writePackages("circle", {
		app = { dependencies = { a = { path = "../a" } } },
		a = { dependencies = { b = { path = "../b" } } },
		b = { dependencies = { c = { path = "../c" } } },
		c = { dependencies = { a = { path = "../a" } } },
	})
	const app = assert(lde.Package.open(path.join(root, "app")))
	app:installDependencies()
	for _, name in ipairs({ "a", "b", "c" }) do
		test.truthy(fs.exists(path.join(app:getModulesDir(), name)), name .. " is installed")
	end
end)

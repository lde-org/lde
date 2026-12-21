const test = require("lde-test")

const lde = require("lde-core")

local features = require("lde-core.package.features")
const bundlePackage = require("lde-core.package.bundle")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")

local tmpBase = path.join(env.tmpdir(), "lde-features-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

const platformFlag = ({ Windows = "windows", Linux = "linux", OSX = "macos", BSD = "bsd" })[jit.os]
const isWindows = jit.os == "Windows"

-- ── platform flags ───────────────────────────────────────────────────────────

test.it("platform flags: the OS's own flag is always on", function()
	local flags = features.platformFlags()
	local found = false
	for _, flag in ipairs(flags) do
		if flag == platformFlag then found = true end
	end
	test.truthy(found)
end)

test.it("platform flags: unix is on for every non-Windows platform", function()
	local defs = features.parse({ unix = { "term" }, windows = { "winapi" } }, "pkg")
	const enabled = features.enabledDependencies(defs, nil)
	if isWindows then
		test.truthy(enabled["winapi"])
		test.falsy(enabled["term"])
	else
		test.truthy(enabled["term"])
		test.falsy(enabled["winapi"])
	end
end)

test.it("platform flags: bsd is mapped (it used to have no flag at all)", function()
	local flags = features.platformFlags()
	test.truthy(#flags >= 1)
	if jit.os == "BSD" then test.equal(flags[1], "bsd") end
end)

test.it("platform flags: an Android target takes an android flag over linux", function()
	features.setTarget({
		name = "android-aarch64-apk", platform = "linux", arch = "aarch64",
		libc = "android", triple = "aarch64-linux-android24", android = true,
	})

	local ok, err = pcall(function()
		local defs = features.parse({
			android = { "android-dep" },
			linux = { "linux-dep" },
			unix = { "unix-dep" },
		}, "pkg")
		local enabled = features.enabledDependencies(defs, nil)
		test.truthy(enabled["android-dep"])
		test.truthy(enabled["unix-dep"])
		test.falsy(enabled["linux-dep"])
	end)

	features.setTarget(nil)
	assert(ok, err)
end)

test.it("platform flags: an iOS target enables ios and unix, never macos", function()
	features.setTarget({
		name = "ios-sim-aarch64-app", platform = "ios-simulator", arch = "aarch64",
		triple = "arm64-apple-ios15.0-simulator", kind = "app", ios = true, sdk = "iphonesimulator",
	})

	local ok, err = pcall(function()
		local defs = features.parse({
			ios = { "ios-dep" },
			macos = { "macos-dep" },
			unix = { "unix-dep" },
		}, "pkg")
		local enabled = features.enabledDependencies(defs, nil)
		test.truthy(enabled["ios-dep"])
		test.truthy(enabled["unix-dep"])
		test.falsy(enabled["macos-dep"], "iOS is Darwin but not macOS; macos-only deps must stay off")

		local flags = features.enabledFlags(defs, nil)
		local hasIos, hasMacos = false, false
		for _, flag in ipairs(flags) do
			if flag == "ios" then hasIos = true end
			if flag == "macos" then hasMacos = true end
		end
		test.truthy(hasIos)
		test.falsy(hasMacos)
	end)

	features.setTarget(nil)
	assert(ok, err)
end)

test.it("platform flags: a device iOS target also enables ios, not macos", function()
	features.setTarget({
		name = "ios-aarch64-app", platform = "ios", arch = "aarch64",
		triple = "arm64-apple-ios15.0", kind = "app", ios = true, sdk = "iphoneos",
	})
	local defs = features.parse({ macos = { "macos-dep" } }, "pkg")
	local flags = features.platformFlags(defs)
	features.setTarget(nil)
	test.equal(flags[1], "ios")
	test.equal(flags[2], "unix")
end)

test.it("platform flags: an Android target falls back to linux when no android flag exists", function()
	features.setTarget({
		name = "android-aarch64-apk", platform = "linux", arch = "aarch64",
		libc = "android", triple = "aarch64-linux-android24", android = true,
	})

	local ok, err = pcall(function()
		local defs = features.parse({ linux = { "linux-dep" }, unix = { "unix-dep" } }, "pkg")
		local enabled = features.enabledDependencies(defs, nil)
		test.truthy(enabled["linux-dep"])
		test.truthy(enabled["unix-dep"])
	end)

	features.setTarget(nil)
	assert(ok, err)
end)

-- ── the list: dependency alias vs module name ────────────────────────────────

test.it("list: a bare name is a dependency alias", function()
	local defs = features.parse({ windows = { "winapi" } }, "mypackage")
	test.truthy(features.enabledDependencies(defs, { "windows" })["winapi"])
	test.equal(features.excludes(defs, { "windows" }), nil)
end)

test.it("list: a <package>. name is a module its flag claims", function()
	-- The documented spelling: the entry is the module name the way require()
	-- spells it, so it always starts with the declaring package's own name and
	-- a dot.
	local defs = features.parse({ vulkan = { "mypackage.vulkan" } }, "mypackage")
	test.equal(next(features.enabledDependencies(defs, { "vulkan" })), nil)
	-- On keeps it, off drops it.
	test.equal(features.excludes(defs, { "vulkan" }), nil)
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "vulkan")
end)

test.it("list: nested module names map onto directories", function()
	local defs = features.parse({ v = { "mypackage.a.b" } }, "mypackage")
	test.equal(features.excludes(defs, { "v" }), nil)
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "a/b")
end)

test.it("list: a foreign package's prefix is not a module name here", function()
	-- `otherpkg.thing` inside `mypackage` is not one of mypackage's modules, so
	-- it stays a dependency alias. The prefix is what disambiguates, and it is
	-- provable: package names are validated to ^[a-z][a-z0-9_-]*[a-z0-9]$, so
	-- they can never contain a dot.
	local defs = features.parse({ v = { "otherpkg.thing" } }, "mypackage")
	test.truthy(features.enabledDependencies(defs, { "v" })["otherpkg.thing"])
	test.equal(features.excludes(defs, nil), nil)
end)

test.it("list: deps and modules can be mixed in one list", function()
	local defs = features.parse({ v = { "luaposix", "mypackage.raw.vulkan" } }, "mypackage")
	test.truthy(features.enabledDependencies(defs, { "v" })["luaposix"])
	test.equal(features.excludes(defs, { "v" }), nil)
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "raw/vulkan")
end)

test.it("list: excludes are sorted and de-duplicated for a stable lockfile", function()
	local defs = features.parse({ a = { "p.b" }, b = { "p.a", "p.b" } }, "p")
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "a,b")
end)

test.it("list: a module claimed by an on flag survives another flag naming it", function()
	local defs = features.parse({ a = { "p.x" }, b = { "p.x" } }, "p")
	test.equal(features.excludes(defs, { "a" }), nil)
	test.equal(features.excludes(defs, { "b" }), nil)
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "x")
end)

test.it("list: nil when nothing is excluded", function()
	-- Every claimed module is on...
	test.equal(features.excludes(features.parse({ x = { "p.a" } }, "p"), { "x" }), nil)
	-- ...and a dependency alias is not a module.
	test.equal(features.excludes(features.parse({ x = { "dep" } }, "p"), nil), nil)
end)

test.it("list: a flag that is off drops its modules", function()
	-- A platform flag is on for the host, so gate on the other one: this must hold
	-- on every runner, not just POSIX.
	const offFlag = jit.os == "Windows" and "linux" or "windows"
	local defs = features.parse({ [offFlag] = { "p.a" } }, "p")
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "a")
end)

test.it("list: a non-list feature value is rejected, not silently ignored", function()
	-- Silently ignoring it would leave a package quietly shipping the files it
	-- claimed for another flag, which is the one failure mode worth being loud about.
	test.errors(function()
		features.parse({ vulkan = { deps = { "x" } } }, "mypackage")
	end)
end)

-- ── what a module name covers ────────────────────────────────────────────────

test.it("match: one module name covers every form the module can ship in", function()
	-- Exclusion matches on the module a file implements, not its filename, so
	-- a native module is gated by the same entry as its Lua twin.
	const defs = features.parse({ w = { "fs.native.core" } }, "fs")
	test.equal(features.excludes(defs, { "w" }), nil)
	local excludes = features.excludes(defs, nil) --[[@as string[] ]]

	test.truthy(features.isExcluded("native/core.lua", excludes))
	test.truthy(features.isExcluded("native/core.so", excludes))
	test.truthy(features.isExcluded("native/core.dll", excludes))
	test.truthy(features.isExcluded("native/core.dylib", excludes))
	-- X/init.lua is the module X, so it is covered too.
	test.truthy(features.isExcluded("native/core/init.lua", excludes))
	test.truthy(features.isExcluded("native/core/init.so", excludes))
end)

test.it("match: a different module is untouched", function()
	local excludes = features.excludes(
		features.parse({ w = { "fs.native.core" } }, "fs"), nil)
		--[[@as string[] ]]

	test.falsy(features.isExcluded("native/other.so", excludes))
	test.falsy(features.isExcluded("nested/native/core.so", excludes))
	test.falsy(features.isExcluded("native/coreX.lua", excludes))
end)

-- ── enabled flags, as build scripts see them ─────────────────────────────────

test.it("enabledFlags: platform flags are on whether or not they are declared", function()
	-- A build script asking `build:feature("linux")` must get true on Linux even
	-- in a package whose manifest never mentions `linux`.
	local flags = features.enabledFlags(features.parse({ custom = { "x" } }, "p"), nil)
	local found = false
	for _, flag in ipairs(flags) do
		if flag == platformFlag then found = true end
	end
	test.truthy(found)
end)

test.it("enabledFlags: requested flags are on even when undeclared", function()
	-- A flag may drive nothing but the build script, so requesting it is enough.
	local flags = features.enabledFlags(nil, { "vulkan" })
	local found = false
	for _, flag in ipairs(flags) do
		if flag == "vulkan" then found = true end
	end
	test.truthy(found)
end)

test.it("enabledFlags: free of duplicates", function()
	const seen = {}
	for _, flag in ipairs(features.enabledFlags(nil, { "b", "a", "b" })) do
		test.falsy(seen[flag])
		seen[flag] = true
	end
end)

-- ── manifest normalization ───────────────────────────────────────────────────

test.it("of(pkg): splits a manifest's lists into deps and modules", function()
	local dir = path.join(tmpBase, "manifest")
	fs.mkdirAll(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "manifest",
		version = "0.1.0",
		features = {
			mixed = { "dep", "manifest.raw.windows" },
			deps  = { "other" },
		},
	}))

	local pkg = lde.Package.open(dir) ---@cast pkg -nil
	local defs = features.of(pkg) ---@cast defs -nil
	local mixed = assert(defs.mixed)
	test.equal(assert(mixed.deps)[1], "dep")
	test.equal(assert(mixed.modules)[1], "raw/windows")
	local depsFlag = assert(defs.deps)
	test.equal(assert(depsFlag.deps)[1], "other")
	test.equal(depsFlag.modules, nil)
end)

test.it("of(pkg): a package with no features yields nil", function()
	local dir = path.join(tmpBase, "nofeatures")
	fs.mkdirAll(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "nofeatures", version = "0.1.0" }))

	local pkg = lde.Package.open(dir) ---@cast pkg -nil
	test.equal(features.of(pkg), nil)
end)

-- ── default: flags a package turns on for itself ─────────────────────────────

test.it("default: is not a flag and enables nothing by itself", function()
	local defs, defaults = features.parse({ default = { "hi" }, hi = { "dep", "p.hi" } }, "p")

	-- The list is returned separately, never as a declared flag.
	test.equal(assert(defs).default, nil)
	test.equal(table.concat(defaults --[[@as string[] ]], ","), "hi")

	-- `hi` stays off until someone asks for it: default is not a request.
	test.equal(next(features.enabledDependencies(defs, nil)), nil)
	test.equal(table.concat(features.excludes(defs, nil) --[[@as string[] ]], ","), "hi")
end)

test.it("default: platform flags are valid even when undeclared", function()
	local defs, defaults = features.parse({ default = { "linux", "unix" } }, "p")
	test.equal(next(defs or {}), nil)
	test.equal(table.concat(defaults --[[@as string[] ]], ","), "linux,unix")
end)

test.it("default: an empty list is allowed", function()
	local _, defaults = features.parse({ default = {}, hi = { "p.hi" } }, "p")
	test.equal(defaults and #defaults, 0)
end)

test.it("default: a non-list value is rejected", function()
	test.errors(function()
		features.parse({ default = { hi = { "p.hi" } } }, "p")
	end)
	test.errors(function()
		features.parse({ default = "hi" }, "p")
	end)
end)

test.it("default: an entry that is not a declared or platform flag is rejected", function()
	test.errors(function()
		features.parse({ default = { "nope" } }, "p")
	end)
	-- The entry cannot name itself.
	test.errors(function()
		features.parse({ default = { "default" } }, "p")
	end)
end)

-- ── excludesFor: manifest beside the modules, then the lockfile ──────────────

test.it("excludesFor: reads the dependency's own manifest when it is adjacent", function()
	local modulesDir = path.join(tmpBase, "adjacent", "target")
	fs.mkdirAll(path.join(modulesDir, "dep"))
	fs.write(path.join(modulesDir, "lde.json"), json.encode({
		name = "dep",
		version = "0.1.0",
		features = {
			windows = { "dep.raw.windows" },
			unix    = { "dep.raw.posix" },
		},
	}))

	-- The host keeps its own backend and drops the other one.
	local excludes = features.excludesFor(modulesDir, "dep", nil)
	---@cast excludes -nil
	if isWindows then
		test.equal(table.concat(excludes, ","), "raw/posix")
	else
		test.equal(table.concat(excludes, ","), "raw/windows")
	end
end)

test.it("excludesFor: falls back to the locked list when there is no manifest", function()
	-- A dependency materialized as a copy (anything with a build.lua) keeps no
	-- lde.json next to its modules, so the resolved list in the lockfile is all
	-- the bundler has to go on.
	local modulesDir = path.join(tmpBase, "locked", "target")
	fs.mkdirAll(path.join(modulesDir, "dep"))

	local excludes = features.excludesFor(modulesDir, "dep", { exclude = { "a" } }) ---@cast excludes -nil
	test.equal(excludes[1], "a")

	test.equal(features.excludesFor(modulesDir, "dep", nil), nil)
end)

-- ── default does not leak into resolution of dependencies ────────────────────

local defdepDir = path.join(tmpBase, "defdep")
fs.mkdirAll(path.join(defdepDir, "src"))
fs.write(path.join(defdepDir, "src", "init.lua"), "return true")
fs.write(path.join(defdepDir, "src", "hi.lua"), "return true")
fs.write(path.join(defdepDir, "lde.json"), json.encode({
	name = "defdep",
	version = "0.1.0",
	features = {
		default = { "hi" },
		hi = { "defdep.hi" },
	},
}))

local noDefaultsAppDir = path.join(tmpBase, "no-defaults-app")
fs.mkdirAll(path.join(noDefaultsAppDir, "src"))
fs.write(path.join(noDefaultsAppDir, "src", "init.lua"), "return true")
fs.write(path.join(noDefaultsAppDir, "lde.json"), json.encode({
	name = "no-defaults-app",
	version = "0.1.0",
	dependencies = { defdep = { path = "../defdep" } }
}))

test.it("default: a dependency installed without features gets none", function()
	local app = lde.Package.open(noDefaultsAppDir) ---@cast app -nil
	app:installDependencies()

	const lockfile = lde.Lockfile.open(app:getLockfilePath()) ---@cast lockfile -nil
	const entry = lockfile:getDependency("defdep") ---@cast entry -nil
	test.equal(entry.features, nil, "resolution must not write defaults into the lock entry")
	test.truthy((table.concat(entry.exclude or {}, ",")):find("hi", 1, true), "the module claimed by the dependency's default flag stays off")
end)

-- ── end to end: a real bundle ────────────────────────────────────────────────

local depDir = path.join(tmpBase, "e2e-dep")
fs.mkdirAll(path.join(depDir, "src", "sub", "nested"))
fs.write(path.join(depDir, "src", "init.lua"), "return { win = true, unix = true }")
fs.write(path.join(depDir, "src", "win.lua"), 'return "windows"')
fs.write(path.join(depDir, "src", "unix.lua"), 'return "unix"')
-- A nested module: `e2e-dep.sub.nested.win` resolves to sub/nested/win.lua.
fs.write(path.join(depDir, "src", "sub", "nested", "win.lua"), 'return "nested"')
-- A native module under the same gating, to prove one entry covers both.
-- The bundler treats only the host's native extension as a native module, so the
-- fixture follows the host (a .so on Windows would just be an inert file).
const nativeExt = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
fs.write(path.join(depDir, "src", "plugin." .. nativeExt), "PLUGIN-BYTES-MARKER")
fs.write(path.join(depDir, "lde.json"), json.encode({
	name = "e2e-dep",
	version = "0.1.0",
	-- Symmetric platform gating: exactly one backend survives, whichever
	-- platform the bundle is built on. This is the shape `fs` uses to stop
	-- being a monorepo.
	features = {
		windows = { "e2e-dep.win" },
		-- Claimed by a flag no platform turns on, so it never survives.
		never   = { "e2e-dep.sub.nested.win" },
		-- Likewise, unless the caller asks for the flag.
		plugin  = { "e2e-dep.plugin" },
		unix    = { "e2e-dep.unix" },
	},
}))

local appDir = path.join(tmpBase, "e2e-app")
fs.mkdirAll(path.join(appDir, "src"))
fs.write(path.join(appDir, "src", "init.lua"), 'return require("e2e-dep")')
fs.write(path.join(appDir, "lde.json"), json.encode({
	name = "e2e-app",
	version = "0.1.0",
	dependencies = { ["e2e-dep"] = { path = "../e2e-dep" } },
}))

test.it("bundle: platform-excluded modules are not in the bundle", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()

	local source = bundlePackage(app, {}) --[[@as string]]

	if isWindows then
		test.truthy(source:find('package.preload["e2e-dep.win"]', 1, true))
		test.falsy(source:find('package.preload["e2e-dep.unix"]', 1, true))
	else
		test.truthy(source:find('package.preload["e2e-dep.unix"]', 1, true))
		test.falsy(source:find('package.preload["e2e-dep.win"]', 1, true))
	end
	-- Claimed only by a flag no platform turns on, so it never survives.
	test.falsy(source:find('package.preload["e2e-dep.sub.nested.win"]', 1, true))
end)

test.it("bundle: the entry point survives exclusion", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	local source = bundlePackage(app, {}) --[[@as string]]
	test.truthy(source:find('package.preload["e2e-dep"]', 1, true))
end)

test.it("bundle: a native module is embedded only when its feature is on", function()
	local dep = lde.Package.open(depDir) ---@cast dep -nil
	dep:installDependencies()
	dep:build()

	const withoutNative = bundlePackage(dep, {}) --[[@as string]]
	const withNative = bundlePackage(dep, { features = { "plugin" } }) --[[@as string]]

	-- The `plugin` flag claims `e2e-dep.plugin`, the fixture's native module.
	test.falsy(withoutNative:find("PLUGIN-BYTES-MARKER", 1, true))
	test.truthy(withNative:find("PLUGIN-BYTES-MARKER", 1, true))
	-- ...and it is a Lua module list, so the Lua half still behaves.
	test.truthy(withoutNative:find('package.preload["e2e-dep"]', 1, true))
end)

test.it("bundle: the filtered bundle still runs", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	local source = bundlePackage(app, {}) --[[@as string]]

	-- Chunk name is absolute on purpose: a bundle that embeds native modules
	-- extracts them next to itself, and a relative name would drop them in the
	-- working directory (i.e. the repo) when the chunk runs.
	const chunk = assert(loadstring(source, "@" .. path.join(tmpBase, "e2e-bundle.lua")))
	const result = chunk()
	test.equal(type(result), "table")
	test.truthy(result.win or result.unix)
end)

test.it("bundle: what a build caches in build.cacheDir never ships", function()
	local dir = path.join(tmpBase, "cache-dep")
	fs.mkdirAll(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return {}")
	-- A library cached for another target beside the one installed, as image and treble do.
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
build:write(build.cacheDir .. "/other-target.]] .. nativeExt .. [[", "CACHED-FOR-ANOTHER-TARGET")
build:write("mod.]] .. nativeExt .. [[", "INSTALLED-MODULE")
]])
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "cache-dep", version = "0.1.0" }))

	local appWithCache = path.join(tmpBase, "cache-app")
	fs.mkdirAll(path.join(appWithCache, "src"))
	fs.write(path.join(appWithCache, "src", "init.lua"), 'return require("cache-dep")')
	fs.write(path.join(appWithCache, "lde.json"), json.encode({
		name = "cache-app",
		version = "0.1.0",
		dependencies = { ["cache-dep"] = { path = "../cache-dep" } },
	}))

	local app = lde.Package.open(appWithCache) ---@cast app -nil
	app:build()
	app:installDependencies()
	test.truthy(fs.exists(path.join(app:getModulesDir(), ".lde-cache", "cache-dep", "other-target." .. nativeExt)),
		"the cache is beside the module dir")

	const source = bundlePackage(app, {}) --[[@as string]]
	test.truthy(source:find("INSTALLED-MODULE", 1, true), "the installed module ships")
	test.falsy(source:find("CACHED-FOR-ANOTHER-TARGET", 1, true), "the cached copy does not")
end)

test.it("bundle: the lockfile records the resolved excludes", function()
	local app = lde.Package.open(appDir) ---@cast app -nil
	const lockfile = lde.Lockfile.open(app:getLockfilePath()) ---@cast lockfile -nil
	const entry = lockfile:getDependency("e2e-dep") ---@cast entry -nil

	-- Module names are resolved to module paths before they land in the lockfile.
	test.truthy((table.concat(entry.exclude or {}, ",")):find("sub/nested/win", 1, true))
end)

test.it("bundle: a locked exclude still applies when the manifest is unreachable", function()
	-- Simulates a dependency materialized as a copy (anything with a build.lua):
	-- no usable lde.json next to its modules, so the resolved list in the
	-- lockfile is all the bundler has to go on.
	local app = lde.Package.open(appDir) ---@cast app -nil
	local adjacent = path.join(app:getModulesDir(), "lde.json")

	fs.write(adjacent, json.encode({ name = "e2e-dep", version = "0.1.0" }))
	local source = bundlePackage(app, {}) --[[@as string]]
	fs.delete(adjacent)

	test.falsy(source:find('package.preload["e2e-dep.sub.nested.win"]', 1, true))
end)

-- ── build:feature, as seen by a build script ─────────────────────────────────

local bfeatDir = path.join(tmpBase, "bfeat")
fs.mkdirAll(path.join(bfeatDir, "src"))
fs.write(path.join(bfeatDir, "src", "init.lua"), "return true")
fs.write(path.join(bfeatDir, "lde.json"), json.encode({
	name = "bfeat",
	version = "0.1.0",
	features = { unix = { "bfeat.win" } },
}))
fs.write(path.join(bfeatDir, "build.lua"), [[
local build = require("lde-build")
build:write("features.txt", table.concat({
	"windows=" .. tostring(build:feature("windows")),
	"unix=" .. tostring(build:feature("unix")),
	"custom=" .. tostring(build:feature("custom")),
	"nope=" .. tostring(build:feature("nope")),
}, "\n"))
]])

test.it("build:feature reports the platform flags to a build script", function()
	local pkg = lde.Package.open(bfeatDir) ---@cast pkg -nil
	pkg:build()

	local written = fs.read(path.join(bfeatDir, "target", "bfeat", "features.txt")) ---@cast written -nil
	test.truthy(written:find("windows=" .. tostring(isWindows), 1, true))
	test.truthy(written:find("unix=" .. tostring(not isWindows), 1, true))
	test.truthy(written:find("nope=false", 1, true))
end)

test.it("build:feature sees a flag the caller asked for", function()
	local pkg = lde.Package.open(bfeatDir) ---@cast pkg -nil
	-- The installer records the flags a dependency entry named; a package built
	-- directly has only the platform's flags, so set them the way the resolver
	-- would. Clear the previous build first: the stamp would otherwise skip it.
	fs.rmdir(pkg:getModulesDir())
	pkg:setFeatures({ "custom", platformFlag })
	pkg:build()

	local written = fs.read(path.join(bfeatDir, "target", "bfeat", "features.txt")) ---@cast written -nil
	test.truthy(written:find("custom=true", 1, true))
end)

-- ── default flags of the root package ────────────────────────────────────────

local rootDefaultsDir = path.join(tmpBase, "rootdefaults")
fs.mkdirAll(path.join(rootDefaultsDir, "src"))
fs.write(path.join(rootDefaultsDir, "src", "init.lua"), "return true")
fs.write(path.join(rootDefaultsDir, "src", "hi.lua"), "return true")
fs.write(path.join(rootDefaultsDir, "lde.json"), json.encode({
	name = "rootdefaults",
	version = "0.1.0",
	features = {
		default = { "hi" },
		hi = { "rootdefaults.hi" },
	},
}))
fs.write(path.join(rootDefaultsDir, "build.lua"), [[
local build = require("lde-build")
build:write("features.txt", table.concat({
	"hi=" .. tostring(build:feature("hi")),
	"default=" .. tostring(build:feature("default")),
}, "\n"))
]])

test.it("default: the root build script sees the package's default flags", function()
	local pkg = lde.Package.open(rootDefaultsDir) ---@cast pkg -nil
	pkg:build()

	local written = fs.read(path.join(rootDefaultsDir, "target", "rootdefaults", "features.txt")) ---@cast written -nil
	test.truthy(written:find("hi=true", 1, true))
	test.truthy(written:find("default=false", 1, true), "`default` is not itself a flag")
end)

test.it("default: installing the root records its default flags", function()
	local pkg = lde.Package.open(rootDefaultsDir) ---@cast pkg -nil
	pkg:installDependencies()

	const flags = pkg:getFeatures()
	local found = false
	for _, flag in ipairs(flags) do
		if flag == "hi" then found = true end
	end
	test.truthy(found, "the root's default flag is on for its build")
end)

test.it("default: the root's default flags keep their modules in a bundle", function()
	local pkg = lde.Package.open(rootDefaultsDir) ---@cast pkg -nil
	test.equal(features.resolverFor(pkg)(pkg:getName()), nil)
end)

-- ── dependency build workers inherit the resolved flags ──────────────────────
-- The install scheduler runs a dependency's build.lua in a fresh process, so the
-- parent must pass the flags the resolver recorded or the worker only sees the
-- package's defaults/platform flags.

local buildWorkerDepDir = path.join(tmpBase, "buildworker-dep")
fs.mkdirAll(path.join(buildWorkerDepDir, "src"))
fs.write(path.join(buildWorkerDepDir, "src", "init.lua"), "return true")
fs.write(path.join(buildWorkerDepDir, "lde.json"), json.encode({
	name = "buildworker-dep",
	version = "0.1.0",
	features = {
		default = { "hi" },
		hi = { "buildworker-dep.hi" },
		alpha = { "buildworker-dep.alpha" },
		beta = { "buildworker-dep.beta" },
	},
}))
fs.write(path.join(buildWorkerDepDir, "build.lua"), [[
local build = require("lde-build")
local flags = {}
for flag in pairs(build.features) do flags[#flags + 1] = flag end
table.sort(flags)
build:write("features.txt", table.concat(flags, ","))
]])

---@param name string
---@param depFeatures string[]?
local function makeBuildWorkerApp(name, depFeatures)
	local dir = path.join(tmpBase, name)
	fs.mkdirAll(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	local dep = { path = "../buildworker-dep" } ---@type lde.Package.Config.PathDependency
	if depFeatures then dep.features = depFeatures end
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = { ["buildworker-dep"] = dep },
	}))
	return dir
end

test.it("build:feature sees a dependency entry's features in the build worker", function()
	local app = lde.Package.open(makeBuildWorkerApp("buildworker-requested", { "alpha" })) ---@cast app -nil
	app:installDependencies()

	local written = fs.read(path.join(app:getModulesDir(), "buildworker-dep", "features.txt")) ---@cast written -nil
	test.truthy(written:find("alpha", 1, true), "the requested feature must reach the build script")
	test.falsy(written:find("beta", 1, true), "an unrequested feature must stay off")
	test.falsy(written:find("hi", 1, true), "the dependency's default must not be applied")
	test.falsy(written:find("default", 1, true))
end)

test.it("default: a dependency build worker gets no implicit defaults", function()
	local app = lde.Package.open(makeBuildWorkerApp("buildworker-plain")) ---@cast app -nil
	app:installDependencies()

	local written = fs.read(path.join(app:getModulesDir(), "buildworker-dep", "features.txt")) ---@cast written -nil
	test.falsy(written:find("hi", 1, true), "the default flag must stay off without a dependent request")
	test.falsy(written:find("default", 1, true))
end)

local test = require("lde-test")

const lde = require("lde-core")
const archiveCache = require("lde-core.global.archive")
const toolchain = require("lde-core.global.toolchain")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")
const process = require("process")
const sea = require("sea")

local tmpBase = path.join(env.tmpdir(), "lde-build-tests")

-- Clean up from any previous test run
fs.rmdir(tmpBase)

--- Creates a package with src directory and source files.
---@param name string # package name, used as the directory name under tmpBase
---@param srcFiles table<string, string> # relative path -> file content
---@param config table? # lde.json contents; defaults to a minimal manifest
local function makePackageWithSrc(name, srcFiles, config)
	fs.mkdir(tmpBase)
	local dir = path.join(tmpBase, name)
	fs.mkdir(dir)

	config = config or {
		name = name,
		version = "0.1.0",
		dependencies = {}
	}

	fs.write(path.join(dir, "lde.json"), json.encode(config))

	local srcDir = path.join(dir, "src")
	fs.mkdir(srcDir)
	fs.mkdir(path.join(dir, "target"))

	for filename, content in pairs(srcFiles) do
		local filePath = path.join(srcDir, filename)
		fs.mkdirAll(path.dirname(filePath))
		fs.write(filePath, content)
	end

	return dir
end

--
-- Package:build (symlink-based, no build script)
--

test.it("Package:build creates a symlink in target/<name>", function()
	local dir = makePackageWithSrc("build-basic", {
		["init.lua"] = 'return "hello"'
	})

	local pkg = assert(lde.Package.open(dir))
	pkg:build()

	local targetDir = pkg:getTargetDir()
	test.truthy(fs.exists(targetDir))
end)

test.it("Package:build target contains the source files", function()
	local dir = makePackageWithSrc("build-contents", {
		["init.lua"] = 'return { version = "1.0" }',
		["helper.lua"] = 'return {}'
	})

	local pkg = assert(lde.Package.open(dir))
	pkg:build()

	local targetDir = pkg:getTargetDir()
	test.truthy(fs.exists(path.join(targetDir, "init.lua")))
	test.truthy(fs.exists(path.join(targetDir, "helper.lua")))
end)

test.it("Package:build is idempotent (can be called twice)", function()
	local dir = makePackageWithSrc("build-idempotent", {
		["init.lua"] = 'return true'
	})

	local pkg = assert(lde.Package.open(dir))
	pkg:build()
	pkg:build()

	test.truthy(fs.exists(pkg:getTargetDir()))
end)

test.it("Package:build replaces a link that points elsewhere without leaving a staging link", function()
	local dir = makePackageWithSrc("build-relink", {
		["init.lua"] = 'return "current"'
	})
	local stale = path.join(tmpBase, "build-relink-stale")
	fs.mkdir(stale)
	fs.write(path.join(stale, "old.lua"), "return 1")

	local pkg = assert(lde.Package.open(dir))
	pkg:build()
	local targetDir = pkg:getTargetDir()
	fs.delete(targetDir)
	fs.mklink(stale, targetDir)

	pkg:build()

	test.truthy(fs.islink(targetDir))
	test.truthy(fs.exists(path.join(targetDir, "init.lua")), "the link points at src again")
	test.falsy(fs.exists(path.join(targetDir, "old.lua")))
	test.falsy(fs.exists(targetDir .. ".lde-link"), "the staging link is renamed away")
end)

--
-- Package:build input invalidation (build.lua packages)
--

test.it("build script runs only when its inputs change", function()
	local dir = makePackageWithSrc("build-incremental", {
		["init.lua"] = 'return 1'
	})

	-- Each run appends a marker; if the script were re-run the marker would grow.
	fs.write(path.join(dir, "build.lua"), [[
local f = assert(io.open("build-count.txt", "a"))
f:write("x")
f:close()
]])

	local pkg = assert(lde.Package.open(dir))
	local count = function() return fs.read(path.join(dir, "build-count.txt")) end

	pkg:build()
	pkg:build()
	pkg:build()

	test.equal(count(), "x", "unchanged inputs must not re-run the script")
	-- the stamp records the input state inside the output dir
	test.truthy(fs.exists(path.join(dir, "target", pkg:getName(), ".lde-build-stamp")))

	-- Every change below also changes the file size, so the mtime/size fast path
	-- cannot mask it.
	fs.write(path.join(dir, "src", "init.lua"), 'return 123456')
	pkg:build()
	test.equal(count(), "xx", "a src change must re-run the script")

	fs.write(path.join(dir, "lde.json"), json.encode({
		name        = "build-incremental",
		version     = "0.20.0",
		description = "a longer config to change the file size",
		dependencies = {}
	}))
	pkg:build()
	test.equal(count(), "xxx", "a config change must re-run the script")

	fs.write(path.join(dir, "build.lua"), [[
local f = assert(io.open("build-count.txt", "a"))
f:write("y")
f:close()
-- extra line to change the file size
]])
	pkg:build()
	test.equal(count(), "xxxy", "a build.lua change must re-run the script")
end)

test.it("build script runs again when an environment variable it reads changes", function()
	local dir = makePackageWithSrc("build-env", { ["init.lua"] = 'return 1' })
	fs.write(path.join(dir, "build.lua"), [[
local flavor = os.getenv("LDE_TEST_FLAVOR") or "none"
local f = assert(io.open("flavors.txt", "a"))
f:write(flavor .. ";")
f:close()
]])
	local pkg = assert(lde.Package.open(dir))
	local built = function() return fs.read(path.join(dir, "flavors.txt")) end
	const previous, unrelated = env.var("LDE_TEST_FLAVOR"), env.var("LDE_TEST_UNRELATED")

	env.set("LDE_TEST_FLAVOR", nil)
	pkg:build()
	pkg:build()
	env.set("LDE_TEST_FLAVOR", "store")
	pkg:build()
	env.set("LDE_TEST_UNRELATED", "x")
	pkg:build()
	env.set("LDE_TEST_FLAVOR", nil)
	pkg:build()
	env.set("LDE_TEST_FLAVOR", previous)
	env.set("LDE_TEST_UNRELATED", unrelated)

	test.equal(built(), "none;store;none;", "only the variable the script names is an input")
	const kept = assert(fs.read(path.join(dir, "target", pkg:getName(), ".lde-build-stamp")))
	test.falsy(kept:find("store", 1, true), "a value is not written down")
end)

--
-- Package:installDependencies with path dependencies
--

test.it("installDependencies installs a local path dependency", function()
	local _ = makePackageWithSrc("install-dep", {
		["init.lua"] = 'return { name = "install-dep" }'
	})

	local mainDir = path.join(tmpBase, "install-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')

	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "install-main",
		version = "0.1.0",
		dependencies = {
			["install-dep"] = { path = "../install-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()

	local depInTarget = path.join(mainDir, "target", "install-dep")
	test.truthy(fs.exists(depInTarget))
	test.truthy(fs.exists(path.join(depInTarget, "init.lua")))
end)

test.it("installDependencies installs multiple dependencies", function()
	makePackageWithSrc("multi-dep-a", {
		["init.lua"] = 'return "a"'
	})

	makePackageWithSrc("multi-dep-b", {
		["init.lua"] = 'return "b"'
	})

	local mainDir = path.join(tmpBase, "multi-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')

	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "multi-main",
		version = "0.1.0",
		dependencies = {
			["multi-dep-a"] = { path = "../multi-dep-a" },
			["multi-dep-b"] = { path = "../multi-dep-b" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()

	test.truthy(fs.exists(path.join(mainDir, "target", "multi-dep-a", "init.lua")))
	test.truthy(fs.exists(path.join(mainDir, "target", "multi-dep-b", "init.lua")))
end)

	test.it("installDependencies skips already-installed symlink dependencies", function()
	makePackageWithSrc("skip-dep", {
		["init.lua"] = 'return "skip"'
	})

	local mainDir = path.join(tmpBase, "skip-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')

	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "skip-main",
		version = "0.1.0",
		dependencies = {
			["skip-dep"] = { path = "../skip-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()
	pkg:installDependencies()

	test.truthy(fs.exists(path.join(mainDir, "target", "skip-dep")))
end)

test.it("installDependencies re-installs when the dep is missing from target/", function()
	makePackageWithSrc("wipe-dep", {
		["init.lua"] = 'return "wipe"'
	})

	local mainDir = path.join(tmpBase, "wipe-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')

	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "wipe-main",
		version = "0.1.0",
		dependencies = {
			["wipe-dep"] = { path = "../wipe-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()

	-- Simulate wiped materialization (e.g. the git cache was deleted, taking
	-- the symlink target with it): drop the dep from target/ entirely.
	fs.rmdir(path.join(mainDir, "target", "wipe-dep"))

	-- The .installed marker still matches the lockfile, but the install must
	-- not be treated as a no-op — the dep has to come back.
	local result = pkg:installDependencies()
	test.falsy(result.isCached)
	test.equal(fs.read(path.join(mainDir, "target", "wipe-dep", "init.lua")), 'return "wipe"')
end)

test.it("installDependencies re-installs when a dep symlink is dangling", function()
	local depDir = makePackageWithSrc("dangling-dep", {
		["init.lua"] = 'return "dangling"'
	})

	local mainDir = path.join(tmpBase, "dangling-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')

	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "dangling-main",
		version = "0.1.0",
		dependencies = {
			["dangling-dep"] = { path = "../dangling-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()
	test.truthy(fs.islink(path.join(mainDir, "target", "dangling-dep")))

	-- Wipe the symlink's target out from under it, like deleting the git cache
	-- dirs in ~/.lde/git: the link itself is still there but nothing resolves.
	-- The .installed marker hash still matches, so without the integrity check
	-- this would be a silent no-op and require() would fail at runtime.
	fs.rmdir(depDir)
	local ok, err = pcall(function() pkg:installDependencies() end)
	if ok then error("install should not treat a dangling dep as installed") end
	test.includes(tostring(err), "dangling-dep")

	-- Restoring the source lets the next install recover cleanly.
	fs.mkdir(depDir)
	fs.mkdir(path.join(depDir, "src"))
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = "dangling-dep",
		version = "0.1.0",
		dependencies = {}
	}))
	fs.write(path.join(depDir, "src", "init.lua"), 'return "dangling"')
	pkg:installDependencies()
	test.equal(fs.read(path.join(mainDir, "target", "dangling-dep", "init.lua")), 'return "dangling"')
end)

test.it("installDependencies relinks a path dep whose link points at another source", function()
	makePackageWithSrc("moved-dep", {
		["init.lua"] = 'return "local"'
	})
	local stale = path.join(tmpBase, "moved-dep-stale")
	fs.mkdir(stale)
	fs.write(path.join(stale, "init.lua"), 'return "stale"')

	local mainDir = path.join(tmpBase, "moved-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "moved-main",
		version = "0.1.0",
		dependencies = {
			["moved-dep"] = { path = "../moved-dep" }
		}
	}))

	-- The link a git version of the dependency left behind: a dep switched to a local path kept it,
	-- because an existing link was taken as already installed.
	fs.mkdir(path.join(mainDir, "target"))
	fs.mklink(stale, path.join(mainDir, "target", "moved-dep"))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()
	test.equal(fs.read(path.join(mainDir, "target", "moved-dep", "init.lua")), 'return "local"')
end)

--
-- installDependencies: build.lua input invalidation for path deps
--

--- A path dep whose build.lua appends to a marker file in the dep dir, so
--- tests can count how many times the build actually ran.
---@param name string
---@param marker string
local function makeBuildScriptDep(name, marker)
	local depDir = makePackageWithSrc(name, {
		["init.lua"] = 'return "' .. name .. '"'
	})
	fs.write(path.join(depDir, "build.lua"), string.format([[
local f = assert(io.open("%s", "a"))
f:write("x")
f:close()
]], marker))
	return depDir
end

--- An app that depends on a path dep by name.
---@param name string
---@param depName string
---@return lde.Package
local function makeAppWithDep(name, depName)
	local mainDir = path.join(tmpBase, name)
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = {
			[depName] = { path = "../" .. depName }
		}
	}))
	local pkg, err = lde.Package.open(mainDir)
	assert(pkg, "open failed: " .. tostring(err))
	return pkg
end

test.it("installDependencies re-runs a path dep's build.lua only when its inputs change", function()
	local depDir = makeBuildScriptDep("install-incremental-dep", "install-incremental-count.txt")
	local pkg = makeAppWithDep("install-incremental-main", "install-incremental-dep")
	local count = function() return fs.read(path.join(depDir, "install-incremental-count.txt")) end

	pkg:installDependencies()
	test.equal(count(), "x")

	-- locked = true forces the full walk (bypassing the .installed fast path) so the
	-- stamp check itself is exercised, not just the root marker.
	pkg:installDependencies(nil, nil, nil, { isLocked = true })
	test.equal(count(), "x", "dep build.lua must not re-run while its inputs are unchanged")

	-- Different size so the mtime/size fast path can't mask the change.
	fs.write(path.join(depDir, "src", "init.lua"), 'return 123456')
	pkg:installDependencies(nil, nil, nil, { isLocked = true })
	test.equal(count(), "xx", "dep build.lua must re-run when the dep's source changed")

	fs.write(path.join(depDir, "build.lua"), string.format([[
local f = assert(io.open("%s", "a"))
f:write("y")
f:close()
-- extra line to change the file size
]], "install-incremental-count.txt"))
	pkg:installDependencies(nil, nil, nil, { isLocked = true })
	test.equal(count(), "xxy", "dep build.lua must re-run when the dep's build.lua changed")
end)

test.it("installDependencies releases every build lock when one dependency's build fails", function()
	makePackageWithSrc("settle-fail-dep", { ["init.lua"] = "return 1" })
	fs.write(path.join(tmpBase, "settle-fail-dep", "build.lua"), 'error("settle-fail-dep refuses to build")\n')
	-- Still building when the other one fails: the install must not leave it running and locked.
	makePackageWithSrc("settle-slow-dep", { ["init.lua"] = "return 2" })
	fs.write(path.join(tmpBase, "settle-slow-dep", "build.lua"), [[
local stop = os.clock() + 1
while os.clock() < stop do end
]])
	local mainDir = path.join(tmpBase, "settle-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), "return true")
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "settle-main",
		version = "0.1.0",
		dependencies = {
			["settle-fail-dep"] = { path = "../settle-fail-dep" },
			["settle-slow-dep"] = { path = "../settle-slow-dep" },
		}
	}))
	local pkg = assert(lde.Package.open(mainDir))

	local ok, err = pcall(pkg.installDependencies, pkg)
	test.falsy(ok, "the failing build fails the install")
	test.includes(tostring(err), "settle-fail-dep")

	-- A lock left here is held by this very process: the next install in it (the source fallback
	-- of `lde x`) waited on it for two minutes before treating it as stale.
	local held = {}
	for entry in assert(fs.readdir(path.join(mainDir, "target"))) do
		if entry.name:find(".lde-lock", 1, true) then held[#held + 1] = entry.name end
	end
	test.equal(#held, 0, "locks left behind: " .. table.concat(held, ", "))
end)

test.it("a build.lua cc call names a compiler that could not run", function()
	makePackageWithSrc("nocc-dep", { ["init.lua"] = "return 1" })
	fs.write(path.join(tmpBase, "nocc-dep", "build.lua"), [[
local build = require("lde-build")
build:cc({ "-c", "missing.c", "-o", "missing.o" })
]])
	local pkg = makeAppWithDep("nocc-main", "nocc-dep")

	const previous = env.var("SEA_CC")
	env.set("SEA_CC", "lde-test-no-such-compiler")
	local ok, err = pcall(pkg.installDependencies, pkg)
	env.set("SEA_CC", previous)

	test.falsy(ok)
	test.includes(tostring(err), "could not run the C compiler `lde-test-no-such-compiler`")
end)

test.it("installDependencies fast path detects a stale path dep build (src change invalidates the cache)", function()
	local depDir = makeBuildScriptDep("install-stale-dep", "install-stale-count.txt")
	local pkg = makeAppWithDep("install-stale-main", "install-stale-dep")

	pkg:installDependencies()
	test.equal(fs.read(path.join(depDir, "install-stale-count.txt")), "x")

	-- Unchanged: the fast path reports cached.
	const isCached = pkg:installDependencies()
	test.truthy(isCached.isCached)
	test.equal(fs.read(path.join(depDir, "install-stale-count.txt")), "x")

	-- The root lockfile/manifest didn't change, but the dep's source did: the
	-- .installed marker alone can't see it, so the fast path must fall back to
	-- a full install that re-runs the dep's build.
	fs.write(path.join(depDir, "src", "init.lua"), 'return 123456789')
	const stale = pkg:installDependencies()
	test.falsy(stale.isCached, "install must not report cached when a dep build is stale")
	test.equal(fs.read(path.join(depDir, "install-stale-count.txt")), "xx",
		"dep build.lua must re-run when its source changed")
end)

--
-- installDependencies: rockspec path dep rebuild stamping
--

test.it("installDependencies rebuilds a rockspec path dep when its source changes", function()
	local rockDir = path.join(tmpBase, "rockspec-stamp")
	fs.mkdir(rockDir)
	fs.mkdir(path.join(rockDir, "src"))
	fs.write(path.join(rockDir, "src", "init.lua"), 'return "v1"')
	fs.write(path.join(rockDir, "rockspec-stamp-1.0-1.rockspec"), [[
package = "rockspec-stamp"
version = "1.0-1"
source = { url = "https://example.com" }
build = { type = "builtin", modules = { ["rockspec-stamp"] = "src/init.lua" } }
]])

	local pkg = makeAppWithDep("rockspec-stamp-main", "rockspec-stamp")
	pkg:installDependencies()
	test.truthy(fs.exists(path.join(pkg:getModulesDir(), "rockspec-stamp", ".lde-built")))

	-- Rewrite the rock's source: a local path dep's sources are not immutable
	-- (unlike a published rock from a luarocks archive), so the stamp must
	-- detect the change and refresh the copy — otherwise `lde run`/`lde test`
	-- on a rockspec project silently serves stale build output.
	fs.write(path.join(rockDir, "src", "init.lua"), 'return "v2"')
	pkg:installDependencies(nil, nil, nil, { isLocked = true })
	local copied = fs.read(path.join(pkg:getModulesDir(), "rockspec-stamp", "init.lua")) ---@cast copied -nil
	test.includes(copied, "v2")
	test.falsy(copied:find("v1", 1, true))
end)

test.it("installDependencies rebuilds a rockspec dep when the rockspec changes", function()
	local rockDir = path.join(tmpBase, "rockspec-change")
	fs.mkdir(rockDir)
	fs.mkdir(path.join(rockDir, "src"))
	fs.write(path.join(rockDir, "src", "init.lua"), 'return "base"')
	fs.write(path.join(rockDir, "src", "extra.lua"), 'return "extra"')
	fs.write(path.join(rockDir, "rockspec-change-1.0-1.rockspec"), [[
package = "rockspec-change"
version = "1.0-1"
source = { url = "https://example.com" }
build = { type = "builtin", modules = { ["rockspec-change"] = "src/init.lua" } }
]])

	local pkg = makeAppWithDep("rockspec-change-main", "rockspec-change")
	pkg:installDependencies()
	test.truthy(fs.exists(path.join(pkg:getModulesDir(), "rockspec-change", "init.lua")))
	test.falsy(fs.exists(path.join(pkg:getModulesDir(), "rockspec-change", "extra.lua")))

	-- Adding a module to the rockspec changes its content, so the buildfn stamp
	-- no longer matches and the build must re-run, copying the new module.
	fs.write(path.join(rockDir, "rockspec-change-1.0-1.rockspec"), [[
package = "rockspec-change"
version = "1.0-1"
source = { url = "https://example.com" }
build = { type = "builtin", modules = {
  ["rockspec-change"] = "src/init.lua",
  ["rockspec-change.extra"] = "src/extra.lua",
} }
]])
	pkg:installDependencies(nil, nil, nil, { isLocked = true })
	test.truthy(fs.exists(path.join(pkg:getModulesDir(), "rockspec-change", "extra.lua")),
		"rockspec change must invalidate the .lde-built stamp and rebuild")
end)

--
-- installDependencies --locked (lockfile-only installs)
--

test.it("locked install fails when a git dep is not pinned in the lockfile", function()
	local mainDir = path.join(tmpBase, "locked-unpinned")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')

	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "locked-unpinned",
		version = "0.1.0",
		dependencies = {
			foo = { git = "https://example.invalid/foo" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	local ok, err = pcall(function()
		pkg:installDependencies(nil, nil, nil, { isLocked = true })
	end)
	test.falsy(ok)
	test.includes(tostring(err), "not pinned")
end)

test.it("locked install allows path deps without lockfile pins", function()
	makePackageWithSrc("locked-path-dep", {
		["init.lua"] = 'return "locked-path-dep"'
	})

	local mainDir = path.join(tmpBase, "locked-path-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "locked-path-main",
		version = "0.1.0",
		dependencies = {
			["locked-path-dep"] = { path = "../locked-path-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	local result = pkg:installDependencies(nil, nil, nil, { isLocked = true })
	test.truthy(fs.exists(path.join(mainDir, "target", "locked-path-dep")))
	test.falsy(result.hasChanged)
	test.equal(result.installs, 1)
	test.equal(result.checked, 1)
end)

test.it("installDevDependencies pins dev deps into the lockfile", function()
	makePackageWithSrc("dev-pinned-dep", {
		["init.lua"] = 'return "dev-pinned-dep"'
	})
	makePackageWithSrc("dev-pinned-runtime", {
		["init.lua"] = 'return "dev-pinned-runtime"'
	})

	local mainDir = path.join(tmpBase, "dev-pinned-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "dev-pinned-main",
		version = "0.1.0",
		dependencies = {
			["dev-pinned-runtime"] = { path = "../dev-pinned-runtime" }
		},
		devDependencies = {
			["dev-pinned-dep"] = { path = "../dev-pinned-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()
	pkg:installDevDependencies()

	local lockfile = pkg:readLockfile()
	test.truthy(lockfile) ---@cast lockfile -nil
	test.truthy(lockfile:getDependency("dev-pinned-dep"), "dev dep should be pinned")
	test.truthy(lockfile:getDependency("dev-pinned-runtime"), "runtime pin should survive the dev commit")
	test.truthy(fs.exists(path.join(mainDir, "target", "dev-pinned-dep")))
	test.truthy(fs.exists(path.join(mainDir, "target", "dev-pinned-runtime")))
end)

--
-- Lockfile
--

test.it("installDependencies writes a lockfile with resolved path dependency", function()
	makePackageWithSrc("lockfile-dep", {
		["init.lua"] = 'return "lockfile-dep"'
	})

	local mainDir = path.join(tmpBase, "lockfile-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "lockfile-main",
		version = "0.1.0",
		dependencies = {
			["lockfile-dep"] = { path = "../lockfile-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()

	const lockPath = path.join(mainDir, "lde.lock")
	test.truthy(fs.exists(lockPath))

	const raw = fs.read(lockPath) ---@cast raw -nil
	local content = json.decode(raw) ---@cast content table
	test.equal(content.version, "1")
	test.equal(content.dependencies["lockfile-dep"].path, "../lockfile-dep")
end)

test.it("installDependencies uses lockfile to pin dependency on reinstall", function()
	makePackageWithSrc("pinned-dep", {
		["init.lua"] = 'return "pinned"'
	})
	makePackageWithSrc("other-dep", {
		["init.lua"] = 'return "other"'
	})

	local mainDir = path.join(tmpBase, "pinned-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "pinned-main",
		version = "0.1.0",
		dependencies = {
			["pinned-dep"] = { path = "../pinned-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()

	-- Manually overwrite the lockfile to point at other-dep instead (keeping the
	-- manifest hash, so the pins stay trustworthy and are applied on reinstall)
	local lockfile = lde.Lockfile.new(path.join(mainDir, "lde.lock"), {
		["pinned-dep"] = { path = "../other-dep" }
	})
	lockfile:setManifestHash(lde.Lockfile.manifestHash(pkg:readConfig()))
	lockfile:save()

	-- Remove the installed symlink/junction so reinstall actually runs
	fs.rmdir(path.join(mainDir, "target", "pinned-dep"))

	-- Reinstall — should use the lockfile's path, getting other-dep's init.lua
	pkg:installDependencies()

	local content = fs.read(path.join(mainDir, "target", "pinned-dep", "init.lua"))
	test.equal(content, 'return "other"')
end)

--
-- Transitive dependencies
--

test.it("installDependencies installs transitive dependencies", function()
	makePackageWithSrc("leaf-dep", {
		["init.lua"] = 'return "leaf"'
	})

	local midDir = path.join(tmpBase, "mid-dep")
	fs.mkdir(midDir)
	fs.mkdir(path.join(midDir, "src"))
	fs.write(path.join(midDir, "src", "init.lua"), 'return require("leaf-dep")')

	fs.write(path.join(midDir, "lde.json"), json.encode({
		name = "mid-dep",
		version = "0.1.0",
		dependencies = {
			["leaf-dep"] = { path = "../leaf-dep" }
		}
	}))

	local rootDir = path.join(tmpBase, "trans-root")
	fs.mkdir(rootDir)
	fs.mkdir(path.join(rootDir, "src"))
	fs.write(path.join(rootDir, "src", "init.lua"), 'return true')

	fs.write(path.join(rootDir, "lde.json"), json.encode({
		name = "trans-root",
		version = "0.1.0",
		dependencies = {
			["mid-dep"] = { path = "../mid-dep" }
		}
	}))

	local pkg = assert(lde.Package.open(rootDir))
	pkg:installDependencies()

	test.truthy(fs.exists(path.join(rootDir, "target", "mid-dep")))
	test.truthy(fs.exists(path.join(rootDir, "target", "leaf-dep")))
end)

--
-- Archive dependencies (URL -> download -> extract -> open)
--

test.it("installDependencies materializes a cached archive dependency", function()
	-- The archive cache dir is keyed by URL; pre-populating it (as if the
	-- download+extract already happened) makes this fully offline while still
	-- exercising the archive dep resolution, lock entry, and build pass.
	local url = "https://example.com/archive-dep-1.0.tar.gz"
	local archiveDir = archiveCache.getArchiveDir(url)
	fs.rmdir(archiveDir)
	fs.mkdirAll(archiveDir)
	fs.write(path.join(archiveDir, "lde.json"), json.encode({
		name = "archive-dep",
		version = "0.1.0",
		dependencies = {}
	}))
	fs.mkdir(path.join(archiveDir, "src"))
	fs.write(path.join(archiveDir, "src", "init.lua"), 'return "from-archive"')

	local mainDir = path.join(tmpBase, "archive-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "archive-main",
		version = "0.1.0",
		dependencies = {
			["archive-dep"] = { archive = url }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()

	test.truthy(fs.exists(path.join(mainDir, "target", "archive-dep", "init.lua")))
	local lockfile = pkg:readLockfile()
	test.truthy(lockfile) ---@cast lockfile -nil
	local entry = lockfile:getDependency("archive-dep")
	test.truthy(entry) ---@cast entry -nil
	test.equal(entry.archive, url)

	local ok, err = pkg:runString('assert(require("archive-dep") == "from-archive")')
	test.truthy(ok, tostring(err))
end)

test.it("installDependencies treats a wiped archive cache as a fresh install", function()
	-- Same setup as above, but the archive cache dir and the materialized dep
	-- are both deleted afterwards: the next install must not report cached.
	local url = "https://example.com/archive-dep-2.tar.gz"
	local archiveDir = archiveCache.getArchiveDir(url)
	fs.rmdir(archiveDir)
	fs.mkdirAll(archiveDir)
	fs.write(path.join(archiveDir, "lde.json"), json.encode({
		name = "archive-dep-2",
		version = "0.1.0",
		dependencies = {}
	}))
	fs.mkdir(path.join(archiveDir, "src"))
	fs.write(path.join(archiveDir, "src", "init.lua"), 'return "v1"')

	local mainDir = path.join(tmpBase, "archive-wipe-main")
	fs.mkdir(mainDir)
	fs.mkdir(path.join(mainDir, "src"))
	fs.write(path.join(mainDir, "src", "init.lua"), 'return true')
	fs.write(path.join(mainDir, "lde.json"), json.encode({
		name = "archive-wipe-main",
		version = "0.1.0",
		dependencies = {
			["archive-dep-2"] = { archive = url }
		}
	}))

	local pkg = assert(lde.Package.open(mainDir))
	pkg:installDependencies()
	test.truthy(fs.exists(path.join(mainDir, "target", "archive-dep-2", "init.lua")))

	-- Wipe the cache dir + the materialized dep, like a user deleting the tar
	-- cache manually: installIsIntact must fall back to a full install. (The
	-- cache is pre-populated again so this stays offline.) Delete the link with
	-- fs.delete: after the cache dir is gone the target link dangles and
	-- fs.rmdir's fs.exists pre-check would no-op on it.
	fs.rmdir(archiveDir)
	fs.delete(path.join(mainDir, "target", "archive-dep-2"))
	fs.mkdirAll(archiveDir)
	fs.mkdir(path.join(archiveDir, "src"))
	fs.write(path.join(archiveDir, "src", "init.lua"), 'return "v1"')
	-- The package metadata must come back too (the cache dir was fully wiped).
	fs.write(path.join(archiveDir, "lde.json"), json.encode({
		name = "archive-dep-2",
		version = "0.1.0",
		dependencies = {}
	}))

	local result = pkg:installDependencies()
	test.falsy(result.isCached, "archive dep must be re-materialized after a cache wipe")
	test.equal(fs.read(path.join(mainDir, "target", "archive-dep-2", "init.lua")), 'return "v1"')
end)

-- Regression: path deps pointing to the same package from different relative starting
-- points must not be treated as conflicts.
test.it("installDependencies does not conflict when two deps reference the same path package differently", function()
	-- shared-dep is referenced by both root (../shared-dep) and mid (../shared-dep, same abs path)
	makePackageWithSrc("shared-dep", { ["init.lua"] = 'return "shared"' })

	-- mid-dep lives one level deeper inside a subdir so its relative path differs
	local midDir = path.join(tmpBase, "conflict-mid")
	fs.mkdir(midDir)
	fs.mkdir(path.join(midDir, "src"))
	fs.write(path.join(midDir, "src", "init.lua"), 'return true')
	fs.write(path.join(midDir, "lde.json"), json.encode({
		name = "conflict-mid",
		version = "0.1.0",
		dependencies = {
			["shared-dep"] = { path = "../shared-dep" }
		}
	}))

	local rootDir = path.join(tmpBase, "conflict-root")
	fs.mkdir(rootDir)
	fs.mkdir(path.join(rootDir, "src"))
	fs.write(path.join(rootDir, "src", "init.lua"), 'return true')
	fs.write(path.join(rootDir, "lde.json"), json.encode({
		name = "conflict-root",
		version = "0.1.0",
		dependencies = {
			["shared-dep"] = { path = "../shared-dep" },
			["conflict-mid"] = { path = "../conflict-mid" }
		}
	}))

	local pkg = assert(lde.Package.open(rootDir))
	-- Should not error
	pkg:installDependencies()

	test.truthy(fs.exists(path.join(rootDir, "target", "shared-dep")))
end)

--
-- Rockspec buildfn: init.lua module mapping regression
--

test.it("rockspec buildfn installs init.lua modules as dir/init.lua not dir.lua", function()
	-- Minimal rockspec with a module that maps to an init.lua (like luacheck.vendor.sha1)
	local rockspecContent = [[
package = "mypkg"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {
    ["mypkg"] = "src/init.lua",
    ["mypkg.sub"] = "src/sub/init.lua",
    ["mypkg.sub.leaf"] = "src/sub/leaf.lua",
  }
}
]]

	local dir = path.join(tmpBase, "rockspec-init-regression")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.mkdir(path.join(dir, "src", "sub"))
	fs.write(path.join(dir, "mypkg-1.0-1.rockspec"), rockspecContent)
	fs.write(path.join(dir, "src", "init.lua"), 'return "mypkg"')
	fs.write(path.join(dir, "src", "sub", "init.lua"), 'return "sub"')
	fs.write(path.join(dir, "src", "sub", "leaf.lua"), 'return "leaf"')

	local pkg = lde.Package.openRockspec(dir)
	test.truthy(pkg) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "mypkg")
	local ok2, err = pkg:runBuildScript(outputDir)
	test.truthy(ok2, err)

	local modulesDir = path.join(dir, "target")
	-- mypkg -> src/init.lua => should be mypkg/init.lua, NOT mypkg.lua
	test.truthy(fs.exists(path.join(modulesDir, "mypkg", "init.lua")))
	test.equal(fs.exists(path.join(modulesDir, "mypkg.lua")), false)
	-- mypkg.sub -> src/sub/init.lua => mypkg/sub/init.lua
	test.truthy(fs.exists(path.join(modulesDir, "mypkg", "sub", "init.lua")))
	-- mypkg.sub.leaf -> src/sub/leaf.lua => mypkg/sub/leaf.lua
	test.truthy(fs.exists(path.join(modulesDir, "mypkg", "sub", "leaf.lua")))
end)

test.it("rockspec buildfn: module key ending in .init installs as dir/init.lua (luasystem pattern)", function()
	local rockspecContent = [[
package = "mysystem"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {
    ["system.init"] = "system/init.lua",
  }
}
]]

	local dir = path.join(tmpBase, "rockspec-dotinit-regression")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "system"))
	fs.write(path.join(dir, "mysystem-1.0-1.rockspec"), rockspecContent)
	fs.write(path.join(dir, "system", "init.lua"), 'return "system"')

	local pkg = lde.Package.openRockspec(dir)
	test.truthy(pkg) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "mysystem")
	local ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)

	local modulesDir = path.join(dir, "target")
	-- system.init -> system/init.lua => should be at target/system/init.lua
	test.truthy(fs.exists(path.join(modulesDir, "system", "init.lua")))
	-- must NOT be at target/system/init/init.lua
	test.equal(fs.exists(path.join(modulesDir, "system", "init", "init.lua")), false)
end)

test.it("rockspec: platform lua modules are not misclassified as native modules", function()
	local platKey = jit.os == "OSX" and "macosx" or jit.os == "Windows" and "win32" or "linux"

	local rockspecContent = string.format([[
package = "mypkg"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {
    ["mypkg.http"] = "src/http.lua",
    ["mypkg.core"] = { sources = { "src/core.c" } },
  },
  platforms = {
    ["%s"] = {
      modules = {
        ["mypkg.extra"] = "src/extra.lua",
        ["mypkg.native"] = { sources = { "src/native.c" } },
      }
    }
  }
}
]], platKey)

	local dir = path.join(tmpBase, "rockspec-module-classify")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "mypkg-1.0-1.rockspec"), rockspecContent)
	fs.write(path.join(dir, "src", "http.lua"), 'return "http"')
	fs.write(path.join(dir, "src", "extra.lua"), 'return "extra"')

	local pkg = lde.Package.openRockspec(dir)
	test.truthy(pkg) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "mypkg")
	pkg:runBuildScript(outputDir) -- may fail on C compile, that's ok

	local modulesDir = path.join(dir, "target")
	-- lua modules must be copied as .lua files, not passed to gcc
	test.truthy(fs.exists(path.join(modulesDir, "mypkg", "http.lua")))
	test.truthy(fs.exists(path.join(modulesDir, "mypkg", "extra.lua")))
	-- must NOT exist as .so (would mean they were misclassified as native)
	test.equal(fs.exists(path.join(modulesDir, "mypkg", "http.so")), false)
	test.equal(fs.exists(path.join(modulesDir, "mypkg", "extra.so")), false)
end)

--
-- runTests: target/tests setup
--

const testFixture = 'return { magic = 42 }'
const testFile = [[
local t = require("lde-test")
local fixture = require("tests.fixture")
t.it("can require tests.fixture", function()
	t.equal(fixture.magic, 42)
end)
]]

test.it("runTests can require tests.fixture without build script", function()
	local dir = makePackageWithSrc("runtests-symlink", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "fixture.lua"), testFixture)
	fs.write(path.join(testsDir, "main.test.lua"), testFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests()

	test.equal(results.failures, 0)
	test.equal(results.error, nil)
end)

test.it("runTests can require tests.fixture with build script", function()
	local dir = makePackageWithSrc("runtests-copy", { ["init.lua"] = 'return true' })

	local f = io.open(path.join(dir, "build.lua"), "w") ---@cast f -nil
	f:write('local f = io.open(os.getenv("LDE_OUTPUT_DIR") .. "/init.lua", "w"); f:write("return true"); f:close()')
	f:close()

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "fixture.lua"), testFixture)
	fs.write(path.join(testsDir, "main.test.lua"), testFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests()

	test.equal(results.failures, 0)
	test.equal(results.error, nil)
end)

-- Package with a build.lua so target/tests is a copy (stamped sync) rather
-- than a symlink.
---@param name string
local function makeBuildScriptPackage(name)
	local dir = makePackageWithSrc(name, { ["init.lua"] = 'return true' })
	fs.write(path.join(dir, "build.lua"), [[
local f = io.open(os.getenv("LDE_OUTPUT_DIR") .. "/init.lua", "w")
f:write("return true")
f:close()
]])
	return dir
end

---@param dir string
---@param file string
local function targetTestsFile(dir, file)
	return path.join(dir, "target", "tests", file)
end

test.it("runTests refreshes target/tests copy when a test helper changes", function()
	local dir = makeBuildScriptPackage("runtests-stamp-change")

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "fixture.lua"), 'return { magic = 42 }')
	fs.write(path.join(testsDir, "main.test.lua"), [[
local t = require("lde-test")
local fixture = require("tests.fixture")
t.it("fixture works", function()
	t.truthy(fixture.magic)
end)
]])

	local pkg = assert(lde.Package.open(dir))
	test.equal(pkg:runTests().failures, 0)

	-- The stamp is written alongside the copy so unchanged runs can skip it.
	test.truthy(fs.exists(targetTestsFile(dir, ".lde-tests-stamp")))

	-- Edit the helper and re-run: the copy must be refreshed so
	-- require("tests.*") never serves stale content. Different size on
	-- purpose — the stamp's size/mtime fast path can't hide the change.
	fs.write(path.join(testsDir, "fixture.lua"), 'return { magic = 777 }')
	test.equal(pkg:runTests().failures, 0)

	local copied = fs.read(targetTestsFile(dir, "fixture.lua")) ---@cast copied -nil
	test.includes(copied, "777")
	test.falsy(copied:find("magic = 42", 1, true))
end)

test.it("runTests skips the target/tests copy when tests/ is unchanged", function()
	local dir = makeBuildScriptPackage("runtests-stamp-skip")

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "main.test.lua"), [[
local t = require("lde-test")
t.it("passes", function() end)
]])

	local pkg = assert(lde.Package.open(dir))
	test.equal(pkg:runTests().failures, 0)

	-- A file dropped into the copy that isn't in tests/ survives the second
	-- run, proving the copy wasn't re-made (a re-copy would wipe it).
	local marker = targetTestsFile(dir, "marker.txt")
	fs.write(marker, "keep me")
	test.equal(pkg:runTests().failures, 0)
	test.truthy(fs.exists(marker))
end)

test.it("runTests refreshes the target/tests copy when a test file is removed", function()
	local dir = makeBuildScriptPackage("runtests-stamp-delete")

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "unused.lua"), 'return "unused"')
	fs.write(path.join(testsDir, "main.test.lua"), [[
local t = require("lde-test")
t.it("passes", function() end)
]])

	local pkg = assert(lde.Package.open(dir))
	test.equal(pkg:runTests().failures, 0)
	test.truthy(fs.exists(targetTestsFile(dir, "unused.lua")))

	fs.delete(path.join(testsDir, "unused.lua"))
	test.equal(pkg:runTests().failures, 0)
	test.falsy(fs.exists(targetTestsFile(dir, "unused.lua")))
end)

test.it("runTests fails when a test file registers no tests", function()
	local dir = makePackageWithSrc("runtests-empty", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "empty.test.lua"), 'local t = require("lde-test")')

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests()

	test.equal(results.failures, 1)
	test.equal(results.total, 1)
	test.equal(#results.files, 1)
	test.equal(results.files[1].error, "No tests were registered")
end)

--
-- runTests: file filter globs
--

const filterTestFile = [[
local t = require("lde-test")
t.it("runs", function() end)
]]

test.it("runTests with single filter runs only matching files", function()
	local dir = makePackageWithSrc("runtests-filter-single", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "foo.test.lua"), filterTestFile)
	fs.write(path.join(testsDir, "bar.test.lua"), filterTestFile)
	fs.write(path.join(testsDir, "baz.test.lua"), filterTestFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests(nil, { "foo*" })

	test.equal(results.failures, 0)
	test.equal(#results.files, 1)
	test.equal(results.files[1].file, "foo.test.lua")
end)

test.it("runTests with multiple filters runs matching files (OR logic)", function()
	local dir = makePackageWithSrc("runtests-filter-multi", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "alpha.test.lua"), filterTestFile)
	fs.write(path.join(testsDir, "beta.test.lua"), filterTestFile)
	fs.write(path.join(testsDir, "gamma.test.lua"), filterTestFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests(nil, { "alpha*", "*gamma*" })

	test.equal(results.failures, 0)
	test.equal(#results.files, 2)
	test.equal(results.total, 2)
end)

test.it("runTests with filter that matches nothing returns empty results", function()
	local dir = makePackageWithSrc("runtests-filter-empty", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "main.test.lua"), filterTestFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests(nil, { "doesnot*exist*" })

	test.equal(results.failures, 0)
	test.equal(#results.files, 0)
	test.equal(results.total, 0)
end)

test.it("runTests without filters runs all test files", function()
	local dir = makePackageWithSrc("runtests-filter-none", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "a.test.lua"), filterTestFile)
	fs.write(path.join(testsDir, "b.test.lua"), filterTestFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests()

	test.equal(results.failures, 0)
	test.equal(#results.files, 2)
	test.equal(results.total, 2)
end)

test.it("runTests with absolute path filter runs only that file", function()
	local dir = makePackageWithSrc("runtests-filter-abspath", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "ohyes.test.lua"), filterTestFile)
	fs.write(path.join(testsDir, "ohno.test.lua"), filterTestFile)

	const absPath = path.join(testsDir, "ohyes.test.lua")
	const filters = { absPath }
	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests(nil, filters)

	test.equal(results.failures, 0)
	test.equal(#results.files, 1)
	test.equal(results.files[1].file, "ohyes.test.lua")
	-- runTests must not rewrite the caller's filter list in place: monorepo
	-- `lde test` runs every package with the same filters.
	test.equal(filters[1], absPath)
end)

test.it("runTests with path-like filter containing glob resolves and matches", function()
	local dir = makePackageWithSrc("runtests-filter-pathglob", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	local subDir = path.join(testsDir, "sub")
	fs.mkdir(testsDir)
	fs.mkdir(subDir)
	fs.write(path.join(testsDir, "one.test.lua"), filterTestFile)
	fs.write(path.join(subDir, "two.test.lua"), filterTestFile)

	const globPath = path.join(testsDir, "sub", "*.test.lua")
	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests(nil, { globPath })

	test.equal(results.failures, 0)
	test.equal(#results.files, 1)
	test.equal(results.files[1].file, "sub" .. path.separator .. "two.test.lua")
end)

--
-- runTests: Teal (.tl) test files are compiled to Lua
-- in target/tests before running, mirroring how build() compiles src/.
--

test.it("runTests compiles Teal (.tl) test files before running", function()
	local dir = makePackageWithSrc("runtests-teal", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "a.test.tl"), [[
local t = require("lde-test")
t.it("teal test passes", function()
	t.equal(40 + 2, 42)
end)
]])

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests()

	test.equal(results.failures, 0)
	test.equal(#results.files, 1)
	-- The runner reports the compiled .lua name, not the .tl source.
	test.equal(results.files[1].file, "a.test.lua")
	-- Compiled Lua landed in target/tests as a real dir (not a symlink).
	test.truthy(fs.exists(targetTestsFile(dir, "a.test.lua")))
	test.falsy(fs.islink(path.join(dir, "target", "tests")))
end)

test.it("runTests maps .tl filters onto the compiled test file", function()
	local dir = makePackageWithSrc("runtests-filter-tl", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "foo.test.tl"), [[
local t = require("lde-test")
t.it("foo runs", function() end)
]])
	fs.write(path.join(testsDir, "bar.test.lua"), filterTestFile)

	local pkg = assert(lde.Package.open(dir))
	local results = pkg:runTests(nil, { "foo.test.tl" })

	test.equal(results.failures, 0)
	test.equal(#results.files, 1)
	test.equal(results.files[1].file, "foo.test.lua")
end)

test.it("runTests swaps a compiled target/tests back to a symlink for pure-Lua tests", function()
	local dir = makePackageWithSrc("runtests-src-lang-to-lua", { ["init.lua"] = 'return true' })

	local testsDir = path.join(dir, "tests")
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "a.test.tl"), [[
local t = require("lde-test")
t.it("teal runs", function() end)
]])

	local pkg = assert(lde.Package.open(dir))
	test.equal(pkg:runTests().failures, 0)
	test.truthy(fs.exists(targetTestsFile(dir, "a.test.lua")))

	-- Drop the .tl test, add a plain Lua one: target/tests must go back to
	-- being a symlink instead of serving the stale compiled copy.
	fs.rmdir(testsDir)
	fs.mkdir(testsDir)
	fs.write(path.join(testsDir, "b.test.lua"), filterTestFile)

	test.equal(pkg:runTests().failures, 0)
	test.equal(#pkg:runTests().files, 1)
	test.truthy(fs.islink(path.join(dir, "target", "tests")))
end)

test.it(
	"rockspec buildfn: array-style sources table compiles native module", function()
		local rockDir = path.join(tmpBase, "array-sources-rock")
		fs.mkdir(rockDir)
		fs.mkdir(path.join(rockDir, "src"))
		fs.write(path.join(rockDir, "src", "greet.c"), [[
#include <stddef.h>
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
extern void lua_pushstring(lua_State *L, const char *s);
extern void lua_createtable(lua_State *L, int narr, int nrec);
extern void lua_setfield(lua_State *L, int idx, const char *k);
extern void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n);
static int greet(lua_State *L) { lua_pushstring(L, "hello"); return 1; }
int luaopen_greet(lua_State *L) {
	lua_createtable(L, 0, 1);
	lua_pushcclosure(L, greet, 0);
	lua_setfield(L, -2, "greet");
	return 1;
}
]])
		fs.write(path.join(rockDir, "greet-1.0.0-1.rockspec"), [[
			package = "greet"
			version = "1.0.0-1"
			source = { url = "git://example.com/greet" }
			build = {
				type = "builtin",
				modules = { greet = { "src/greet.c" } }
			}
		]])

		local appDir = path.join(tmpBase, "array-sources-app")
		fs.mkdir(appDir)
		fs.mkdir(path.join(appDir, "src"))
		fs.write(path.join(appDir, "src", "init.lua"),
			'local m = require("greet"); assert(m.greet() == "hello")')
		fs.write(path.join(appDir, "lde.json"), json.encode({
			name = "array-sources-app",
			version = "0.1.0",
			dependencies = { greet = { path = "../array-sources-rock" } }
		}))

		const app = lde.Package.open(appDir) ---@cast app -nil
		app:installDependencies()
		local ok, err = app:runFile()
		if not ok then print(err) end
		test.truthy(ok)
	end)

--
-- Regression: src.sources as a string (not a table) must not crash ipairs
--

test.it("rockspec: sources = 'file.c' (string) is accepted without crashing", function()
	local dir = path.join(tmpBase, "string-sources-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "string-sources-1.0-1.rockspec"), [[
package = "string-sources"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {
    foo = { sources = "src/foo.c" },
  }
}
]])
	-- openRockspec must not error even though sources is a string
	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil
end)

--
-- Regression: build.install.lua files must be copied to target
--

test.it("rockspec: install.lua files are copied to target modulesDir", function()
	local dir = path.join(tmpBase, "install-lua-rock")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "lua"))
	fs.mkdir(path.join(dir, "lua", "mypkg"))
	fs.write(path.join(dir, "lua", "mypkg", "util.lua"), 'return "util"')
	fs.write(path.join(dir, "install-lua-1.0-1.rockspec"), [[
package = "install-lua"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {},
  install = {
    lua = {
      ["mypkg.util"] = "lua/mypkg/util.lua",
    }
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "install-lua")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- mypkg.util -> lua/mypkg/util.lua => target/mypkg/util.lua
	test.truthy(fs.exists(path.join(dir, "target", "mypkg", "util.lua")))
end)

--
-- Regression: array-style install.bin should use basename, not full relative path
--

test.it("rockspec: array-style install.bin uses basename as bin name and target location", function()
	local dir = path.join(tmpBase, "array-bin-rock")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "bin"))
	fs.write(path.join(dir, "bin", "myscript"), 'print("hi")')
	fs.write(path.join(dir, "array-bin-1.0-1.rockspec"), [[
package = "array-bin"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {},
  install = {
    bin = { "bin/myscript" }
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "array-bin")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- file must land at target/array-bin/myscript, not target/array-bin/bin/myscript
	test.truthy(fs.exists(path.join(outputDir, "myscript")))
	test.equal(fs.exists(path.join(outputDir, "bin", "myscript")), false)

	-- readConfig must return bin = "myscript", not "bin/myscript"
	local cfg = pkg:readConfig()
	test.equal(cfg.bin, "myscript")
end)

--
-- Regression: build.install.lib/bin entries are copied after the build ran
-- (LuaRocks' install_files pass), including entries naming artifacts inside
-- the cmake build dir.
--

test.it("rockspec: cmake install.lib/bin entries resolve below build.luarocks", function()
	-- yuescript's rockspec declares install.lib = { "build.luarocks/yue.so" }
	-- and install.bin = { "build.luarocks/yue" } while its CMakeLists ends with
	-- install(CODE "") — the build produces both artifacts, but only the
	-- install table puts them in the tree. lde configured cmake into build.lde
	-- and copied neither, so `lde add rocks:yuescript` reported success after
	-- installing nothing at all.
	if not process.exec("cmake", { "--version" }) then return end -- cmake backend test

	local dir = path.join(tmpBase, "cmake-install-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "yue.so.in"), "not really a module")
	fs.write(path.join(dir, "yuetool.in"), "#!/bin/sh\necho yue\n")
	fs.write(path.join(dir, "CMakeLists.txt"), [[
cmake_minimum_required(VERSION 3.10)
project(fakeyue NONE)
add_custom_target(artifacts ALL
  COMMAND "${CMAKE_COMMAND}" -E copy "${CMAKE_CURRENT_SOURCE_DIR}/yue.so.in" "${CMAKE_BINARY_DIR}/yue.so"
  COMMAND "${CMAKE_COMMAND}" -E copy "${CMAKE_CURRENT_SOURCE_DIR}/yuetool.in" "${CMAKE_BINARY_DIR}/yuetool")
install(CODE "")
]])
	fs.write(path.join(dir, "cmake-install-1.0-1.rockspec"), [[
package = "cmake-install"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "cmake",
  install = {
    lib = { "build.luarocks/yue.so" },
    bin = { "build.luarocks/yuetool" },
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "cmake-install")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- lib entries land in the module dir (target/?<ext> is on cpath)...
	test.truthy(fs.exists(path.join(dir, "target", "yue.so")), "install.lib must land in the module dir")
	-- ...and bin entries in the package target dir, where readConfig looks.
	test.truthy(fs.exists(path.join(outputDir, "yuetool")), "install.bin must land in the target dir")
	test.equal(pkg:readConfig().bin, "yuetool")
end)

test.it("rockspec: a declared install file the build never produced fails the install", function()
	-- The copy used to be a silent no-op, so the package installed zero files
	-- and reported success; every later require()/`lde x` then failed with an
	-- unrelated error.
	local dir = path.join(tmpBase, "missing-install-lib-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "missing-lib-1.0-1.rockspec"), [[
package = "missing-lib"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "none",
  install = {
    lib = { "nonexistent.so" }
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local ok, berr = pkg:runBuildScript(path.join(dir, "target", "missing-lib"))
	test.falsy(ok, "a missing install.lib file must fail the build")
	test.includes(berr or "", "nonexistent.so")
end)

test.it("rockspec: make install entries are copied when the Makefile installs nothing", function()
	-- LuaRocks copies build.install after the backend ran, so the rockspec's
	-- declared artifacts land even when the Makefile has no install target of
	-- its own.
	local dir = path.join(tmpBase, "make-install-files-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "prebuilt.so"), "not really a module")
	fs.write(path.join(dir, "Makefile"), "build:\n\t@true\n\ninstall:\n\t@true\n")
	fs.write(path.join(dir, "make-install-files-1.0-1.rockspec"), [[
package = "make-install-files"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "make",
  install = {
    lib = { "prebuilt.so" },
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local ok, berr = pkg:runBuildScript(path.join(dir, "target", "make-install-files"))
	test.truthy(ok, berr)
	test.truthy(fs.exists(path.join(dir, "target", "prebuilt.so")))
end)

test.it("rockspec: array install.lua entries install under their basename (semver pattern)", function()
	-- A type="none" rock (e.g. luarocks semver) lists its module in
	-- build.install.lua as a bare array entry. The basename-derived module name
	-- must not keep the trailing dot (which used to produce target/semver/.lua
	-- and make require("semver") fail).
	local dir = path.join(tmpBase, "array-install-none-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "semver.lua"), 'return { version = "1.0" }')
	fs.write(path.join(dir, "none-install-1.0-1.rockspec"), [[
package = "none-install"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "none",
  install = {
    lua = { "semver.lua" }
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "none-install")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- The module lands at target/semver.lua, not target/semver/.lua.
	test.truthy(fs.exists(path.join(dir, "target", "semver.lua")))
	test.falsy(fs.exists(path.join(dir, "target", "semver", ".lua")),
		"the module must not land under a dir named after itself with a leading-dot filename")
end)

--
-- Regression: platform build.install.lua must merge over the base build, and
-- array-style lua entries install under their basename (LuaSec pattern).
--

test.it("rockspec: platform install.lua merges and array keys use basename", function()
	local platKey = jit.os == "OSX" and "macosx" or jit.os == "Windows" and "win32" or "linux"

	local dir = path.join(tmpBase, "plat-install-lua-rock")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "ssl.lua"), 'return "ssl"')
	fs.write(path.join(dir, "src", "https.lua"), 'return "https"')
	fs.write(path.join(dir, "plat-install-1.0-1.rockspec"), string.format([[
package = "plat-install"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {},
  platforms = {
    ["%s"] = {
      install = {
        lua = {
          "src/ssl.lua",
          ["ssl.https"] = "src/https.lua",
        }
      }
    }
  }
}
]], platKey))

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "plat-install")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- array key "src/ssl.lua" must land as target/ssl.lua (basename),
	-- not target/src/ssl.lua
	test.truthy(fs.exists(path.join(dir, "target", "ssl.lua")))
	test.equal(fs.exists(path.join(dir, "target", "src", "ssl.lua")), false)
	-- string key ssl.https -> target/ssl/https.lua
	test.truthy(fs.exists(path.join(dir, "target", "ssl", "https.lua")))
end)

test.it("rockspec: platform install_command overrides the base command", function()
	-- On Windows this also proves the "windows" platform key is found by the
	-- win32 fallback chain.
	local platKey = jit.os == "OSX" and "macosx" or jit.os == "Windows" and "windows" or "linux"

	local dir = path.join(tmpBase, "plat-command-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "write-marker.lua"), [[
local f = assert(io.open(arg[1] .. ".txt", "w"))
f:write(arg[1])
f:close()
]])
	fs.write(path.join(dir, "plat-command-1.0-1.rockspec"), string.format([[
package = "plat-command"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "command",
  install_command = "$(LUA) write-marker.lua base",
  platforms = {
    ["%s"] = {
      install_command = "$(LUA) write-marker.lua platform",
    }
  }
}
]], platKey))

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "plat-command")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	test.truthy(fs.exists(path.join(dir, "platform.txt")), "the platform install_command must run")
	test.falsy(fs.exists(path.join(dir, "base.txt")), "the base install_command must be overridden")
end)

--
-- Regression: rockspec native modules must honor incdirs (LuaSec bundles its
-- luasocket headers under src/luasocket and includes <luasocket/io.h>).
--

test.it("rockspec: native compile honors module incdirs", function()
	local dir = path.join(tmpBase, "incdirs-rock")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.mkdir(path.join(dir, "src", "inc"))
	fs.write(path.join(dir, "src", "inc", "greet.h"), "int lde_incdir_ok(void);\n")
	fs.write(path.join(dir, "src", "greet.c"), [[
#include <greet.h>
#include <stddef.h>
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
extern void lua_pushinteger(lua_State *L, int n);
int lde_incdir_ok(void) { return 42; }
static int greet(lua_State *L) { lua_pushinteger(L, lde_incdir_ok()); return 1; }
int luaopen_greet(lua_State *L) { return 0; }
]])
	fs.write(path.join(dir, "incdirs-1.0-1.rockspec"), [[
package = "incdirs"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "builtin",
  modules = {
    greet = {
      sources = { "src/greet.c" },
      incdirs = { "src/inc" },
    }
  }
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "incdirs")
	local ok, berr = pkg:runBuildScript(outputDir)
	-- Without incdirs support this fails: greet.h not found
	test.truthy(ok, berr)
	test.truthy(fs.exists(path.join(dir, "target", "greet." .. (jit.os == "Windows" and "dll" or "so"))))
end)

--
-- Regression: a string-valued `libraries` (and string sources/libdirs/defines)
-- must be treated as a one-element list (lzlib declares `libraries = "z"` and
-- `libdirs = "$(ZLIB_LIBDIR)"`; without this the link drops -lz and the .so
-- fails with "undefined symbol: inflate"). Pure unit test: no compiler, no
-- platform-specific link inspection (ldd/otool/objdump all differ per OS).
--

test.it("rockspec: string-valued native module fields are normalized to lists", function()
	local hasArg = function(args, want)
		for _, a in ipairs(args) do
			if a == want then return true end
		end
		return false
	end

	-- Every string field becomes a one-element list.
	local src = lde.Package.normalizeNativeModule({
		sources = "src/ztest.c",
		defines = "STR_LIB_TEST",
		incdirs = "$(LUA_INCDIR)",
		libdirs = "$(LUA_LIBDIR)",
		libraries = "c",
	})
	test.equal("src/ztest.c", src.sources[1])
	test.equal("STR_LIB_TEST", src.defines[1])
	test.equal("$(LUA_INCDIR)", src.incdirs[1])
	test.equal("$(LUA_LIBDIR)", src.libdirs[1])
	test.equal("c", src.libraries[1])

	-- Build-level defaults apply when a module omits a field.
	const withDefaults = lde.Package.normalizeNativeModule({ sources = { "a.c" } }, {
		libraries = "z",
		defines = "FOO",
	})
	test.equal("z", withDefaults.libraries[1])
	test.equal("FOO", withDefaults.defines[1])

	-- The normalized fields are passed through to the compiler invocation.
	-- Expected flags are built with path.join so the assertions match the
	-- platform-native separators the code produces on Windows too.
	const incFlag = "-I" .. path.join("/lj", "include")
	const libFlag = "-L" .. path.join("/lj", "lib")
	const srcPath = path.join("/pkg", "src/ztest.c")
	local args = lde.Package.nativeGccArgs(src, {
		packageDir = "/pkg",
		modulesDir = "/pkg/target",
		luajitPath = "/lj",
		destAbs = "/pkg/target/ztest.so",
		jitOS = "Linux",
	})
	test.truthy(hasArg(args, "-lc"), "expected -lc to be passed")
	test.truthy(hasArg(args, "-DSTR_LIB_TEST"), "expected -DSTR_LIB_TEST to be passed")
	test.truthy(hasArg(args, incFlag), "expected " .. incFlag .. " to be passed")
	test.truthy(hasArg(args, libFlag), "expected " .. libFlag .. " to be passed")
	test.truthy(hasArg(args, srcPath), "expected " .. srcPath .. " to be passed")
	test.truthy(hasArg(args, "/pkg/target/ztest.so"), "expected the output path to be passed")

	-- Unknown $(VAR) placeholders are skipped rather than passed through raw.
	const skipped = lde.Package.nativeGccArgs({ sources = { "a.c" }, libdirs = { "$(ZLIB_LIBDIR)" } }, {
		packageDir = "/pkg",
		modulesDir = "/pkg/target",
		luajitPath = "/lj",
		destAbs = "/out/a.so",
		jitOS = "Linux",
	})
	for _, a in ipairs(skipped) do
		test.falsy(a:find("ZLIB_LIBDIR", 1, true), "unresolved placeholder leaked into args")
	end
end)

test.it("rockspec: native module compile args carry the cross -target flag", function()
	local hasArg = function(args, want)
		for _, arg in ipairs(args) do
			if arg == want then return true end
		end
		return false
	end

	local args = lde.Package.nativeGccArgs({ sources = { "a.c" } }, {
		packageDir = "/pkg",
		modulesDir = "/pkg/target",
		luajitPath = "/lj",
		destAbs = "/pkg/target/a.so",
		jitOS = "Linux",
		targetFlag = "--target=aarch64-linux-gnu",
	})
	test.truthy(hasArg(args, "--target=aarch64-linux-gnu"), "expected the -target flag first")
	test.equal(args[1], "--target=aarch64-linux-gnu", "-target must be the first arg")

	-- Without a target flag (native build) the arg list is unchanged.
	local native = lde.Package.nativeGccArgs({ sources = { "a.c" } }, {
		packageDir = "/pkg",
		modulesDir = "/pkg/target",
		luajitPath = "/lj",
		destAbs = "/pkg/target/a.so",
		jitOS = "Linux",
	})
	test.falsy(native[1]:find("^%-%-target"), "no -target flag for native builds")
	test.truthy(hasArg(native, "-shared"))
	if jit.os ~= "Windows" then
		test.truthy(hasArg(native, "-fPIC"), "POSIX shared libraries need -fPIC")
	end
end)

test.it("rockspec: -fPIC is only passed for non-Windows targets", function()
	local function hasArg(args, want)
		for _, arg in ipairs(args) do
			if arg == want then return true end
		end
		return false
	end

	local function argsFor(ctx)
		return lde.Package.nativeGccArgs({ sources = { "a.c" } }, {
			packageDir = "/pkg",
			modulesDir = "/pkg/target",
			luajitPath = "/lj",
			destAbs = "/pkg/target/a.so",
			jitOS = ctx.jitOS,
			-- Never nil: an unset flag falls back to the ambient build target, which
			-- on a Windows host is a windows triple and would suppress -fPIC here.
			targetFlag = ctx.targetFlag or "",
		})
	end

	test.falsy(hasArg(argsFor({ jitOS = "Windows" }), "-fPIC"), "Windows host must not get -fPIC")
	test.falsy(
		hasArg(argsFor({ jitOS = "Linux", targetFlag = "--target=x86_64-w64-windows-gnu" }), "-fPIC"),
		"Windows GNU cross target must not get -fPIC")
	test.falsy(
		hasArg(argsFor({ jitOS = "Linux", targetFlag = "--target=i686-pc-windows-msvc" }), "-fPIC"),
		"Windows MSVC cross target must not get -fPIC")
	test.truthy(hasArg(argsFor({ jitOS = "Linux" }), "-fPIC"), "ELF host keeps -fPIC")
	test.truthy(
		hasArg(argsFor({ jitOS = "Linux", targetFlag = "--target=aarch64-linux-gnu" }), "-fPIC"),
		"ELF cross target keeps -fPIC")
	test.truthy(hasArg(argsFor({ jitOS = "OSX" }), "-fPIC"), "MachO host keeps -fPIC")
end)

--
-- Regression: make build.variables / install_variables substitution + bin promotion
--

--
-- lde-build exposed to build scripts via preload
--

test.it("build script env: overrides are restored, not left empty", function()
	-- Restoring an unset variable with "" left MAKE/CC/LDE_OUTPUT_DIR defined
	-- but empty for the rest of the process. An empty MAKE makes any later
	-- `cmake --build` do nothing while exiting 0 ("gmake: s: No such file or
	-- directory"), so a cmake rock installed after a build script silently
	-- skipped its build.
	local dir = path.join(tmpBase, "build-script-env")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "build-script-env",
		version = "0.1.0",
		dependencies = {}
	}))
	fs.write(path.join(dir, "build.lua"), [[
assert(os.getenv("MAKE") and os.getenv("MAKE") ~= "", "MAKE must be exported during the build")
assert(os.getenv("CC") and os.getenv("CC") ~= "", "CC must be exported during the build")
assert(os.getenv("LDE_OUTPUT_DIR") and os.getenv("LDE_OUTPUT_DIR") ~= "", "LDE_OUTPUT_DIR must be exported during the build")
]])

	local pkg = assert(lde.Package.open(dir))
	const beforeMAKE = env.var("MAKE")
	const beforeCC = env.var("CC")
	const beforeOutputDir = env.var("LDE_OUTPUT_DIR")

	local ok, err = pkg:runBuildScript(path.join(dir, "target", pkg:getName()))
	test.truthy(ok, err)

	test.equal(env.var("MAKE"), beforeMAKE, "MAKE must be restored to its previous value")
	test.equal(env.var("CC"), beforeCC, "CC must be restored to its previous value")
	test.equal(env.var("LDE_OUTPUT_DIR"), beforeOutputDir, "LDE_OUTPUT_DIR must be restored to its previous value")
end)

test.it("build script can require('lde-build') and uses correct outDir", function()
	local dir = path.join(tmpBase, "ldebuild-exposed")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return true')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-exposed",
		version = "0.1.0",
		dependencies = {}
	}))

	-- build.lua that uses lde-build to write a file
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
build:write("output.txt", "hello from lde-build")
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())
	local ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)

	const writtenPath = path.join(outputDir, "output.txt")
	test.truthy(fs.exists(writtenPath))
	test.equal(fs.read(writtenPath), "hello from lde-build")
end)

test.it("build script object link records static objects after the object is deleted", function()
	local dir = path.join(tmpBase, "ldebuild-link-object")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "src", "thing.c"), [[
#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT
#endif
EXPORT int probe_value(void) { return 42; }
]])
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-link-object",
		version = "0.1.0",
		dependencies = {}
	}))

	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
local ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")

local compileArgs = { "-c", "-O2" }
if jit.os ~= "Windows" then compileArgs[#compileArgs + 1] = "-fPIC" end
compileArgs[#compileArgs + 1] = "thing.c"
compileArgs[#compileArgs + 1] = "-o"
compileArgs[#compileArgs + 1] = "thing.o"
build:cc(compileArgs)

build:cc({ "-shared", "-o", "bridge." .. ext, "thing.o" })
build:delete("thing.o")
]])

	local pkg = assert(lde.Package.open(dir))
	const outputDir = path.join(dir, "target", pkg:getName())
	const ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)
	test.falsy(fs.exists(path.join(outputDir, "thing.o")), "the build script must delete its object after linking")

	const staticlib = require("lde-core.package.staticlib")
	const nativeext = require("lde-core.package.nativeext")
	const ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
	const files = nativeext.scan(outputDir, {
		exts = { ext },
		rootName = pkg:getName(),
		excludesFor = function() return {} end,
	})
	const collected = staticlib.collect(pkg, files)
	test.equal(#collected.fellBack, 0, "a link from an object must not fall back to embedding")
	test.equal(#collected.shared, 0)
	test.equal(#collected.objects, 1)
	const object = collected.objects[1] or ""
	test.truthy(fs.exists(object), "the copied object must exist")
	test.includes(object, ".lde-static", "the object must be copied beside the artifact")
	for _, lib in ipairs(collected.libs) do
		test.falsy(path.basename(lib) == "liblde_stub.a", "the dev link's import stub must not reach the executable")
	end
end)

---@param list string[]
---@param want string
local function hasArg(list, want)
	for _, value in ipairs(list) do
		if value == want then return true end
	end
	return false
end

---@param value string
local function shellQuote(value)
	return "'" .. value:gsub("'", "'\\''") .. "'"
end

---@param machine number
local function elfHeader(machine)
	return "\127ELF\2\1\1" .. string.rep("\0", 9)
		.. string.char(1, 0, machine % 256, math.floor(machine / 256))
end

---@param cpuType number
local function machOHeader(cpuType)
	return "\207\250\237\254"
		.. string.char(cpuType % 256, math.floor(cpuType / 256) % 256,
			math.floor(cpuType / 65536) % 256, math.floor(cpuType / 16777216))
end

test.skipIf(jit.os == "Windows")("build script shared link records framework flags for the final link", function()
	const dir = path.join(tmpBase, "ldebuild-link-framework")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "src", "thing.c"), "int probe_value(void) { return 42; }\n")
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-link-framework",
		version = "0.1.0",
		dependencies = {}
	}))
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
local ext = jit.os == "OSX" and "dylib" or "so"
build:cc({ "-shared", "-framework", "Foo", "-weak_framework", "Bar", "-o", "bridge." .. ext, "thing.c" })
]])

	const realCC = toolchain.getCCBin()
	const wrapper = path.join(dir, "wrap-cc.sh")
	-- A shebang is resolved by the kernel without PATH; /bin/sh is not universal (Termux/Android).
	const shellPath = require("lde-core.global.toolchain").getShellPath()
	fs.write(wrapper, "#!" .. shellPath .. "\nreal=" .. shellQuote(realCC) .. "\n" .. [[
count=$#
i=0
while [ "$i" -lt "$count" ]; do
	a="$1"
	shift
	i=$((i + 1))
	case "$a" in
		-framework|-weak_framework)
			shift
			i=$((i + 1))
			;;
		*)
			set -- "$@" "$a"
			;;
	esac
done
exec "$real" "$@"
]])
	fs.chmod(wrapper, tonumber("755", 8))

	const savedCC = env.var("SEA_CC")
	env.set("SEA_CC", wrapper)
	local ok, err = pcall(function()
		const pkg = assert(lde.Package.open(dir))
		const outputDir = path.join(dir, "target", pkg:getName())
		const built, berr = pkg:runBuildScript(outputDir)
		test.truthy(built, berr)

		const files = require("lde-core.package.nativeext").scan(outputDir, {
			exts = { "so", "dylib" },
			rootName = pkg:getName(),
			excludesFor = function() return {} end,
		})
		const collected = require("lde-core.package.staticlib").collect(pkg, files)
		test.equal(#collected.fellBack, 0,
			"a framework link must stay statically linkable: "
				.. tostring(collected.fellBack[1] and collected.fellBack[1].reason))
		test.truthy(hasArg(collected.libs, "-Wl,-framework,Foo"), "the framework must be recorded as one token")
		test.truthy(hasArg(collected.libs, "-Wl,-weak_framework,Bar"), "a weak framework must be recorded as one token")
	end)
	env.set("SEA_CC", savedCC)
	if not ok then error(err, 0) end
end)

test.it("CMake link recovery folds framework flags into consumable linker tokens", function()
	const dir = path.join(tmpBase, "cmake-framework")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "src", "bridge.c"), [[
#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT
#endif
EXPORT int probe_value(void) { return 42; }
]])
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "cmake-framework",
		version = "0.1.0",
		dependencies = {}
	}))

	const pkg = assert(lde.Package.open(dir))
	const outputDir = path.join(dir, "target", pkg:getName())
	const ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
	const artifact = "bridge." .. ext
	fs.mkdirAll(path.join(outputDir, "build"))
	const cc = toolchain.getCCBin()
	const ccArgs = { "-shared", "-o", path.join(outputDir, artifact), path.join(dir, "src", "bridge.c") }
	if jit.os ~= "Windows" then table.insert(ccArgs, 1, "-fPIC") end
	const code, _, stderr = process.exec(cc, ccArgs)
	test.equal(code, 0, "shared library compile failed: " .. tostring(stderr))

	-- The object header matches the host arch this collect targets natively.
	local machine = jit.arch == "x64" and 62 or 183
	local object = elfHeader(machine)
	const buildDir = path.join(outputDir, "build")
	fs.write(path.join(buildDir, "CMakeCache.txt"), "CMAKE_BUILD_TYPE:STRING=Release\n")
	fs.write(path.join(buildDir, "src.o"), object)
	fs.write(path.join(buildDir, "build.ninja"), "build " .. artifact .. ": C_LINKER src.o\n"
		.. "\tLINK_LIBRARIES = -framework Foo -weak_framework Bar -lm\n")

	const files = require("lde-core.package.nativeext").scan(outputDir, {
		exts = { ext },
		rootName = pkg:getName(),
		excludesFor = function() return {} end,
	})
	const staticlib = require("lde-core.package.staticlib")
	const collected = staticlib.collect(pkg, files)
	test.equal(#collected.fellBack, 0,
		"recovered objects of the host arch must be used: "
			.. tostring(collected.fellBack[1] and collected.fellBack[1].reason))
	test.truthy(hasArg(collected.libs, "-Wl,-framework,Foo"), "the framework must be folded into one token")
	test.truthy(hasArg(collected.libs, "-Wl,-weak_framework,Bar"), "a weak framework must be folded into one token")
	test.truthy(hasArg(collected.libs, "-lm"), "ordinary linker flags must stay unchanged")

	-- A recovered host object must be refused when compiling for another arch. The target is a
	-- plain cross triple rather than Android, whose compiler lookup needs an NDK the runner may not
	-- have, and it is put back however the collect ends: a target left set turns every later test
	-- in the file into a cross build.
	fs.write(path.join(buildDir, "src.o"), elfHeader(62))
	const previousTarget = toolchain.getTarget()
	toolchain.setTarget(assert(sea.getTarget("linux-aarch64")))
	const collectedOk, mismatched = pcall(staticlib.collect, pkg, files)
	toolchain.setTarget(previousTarget)
	if not collectedOk then error(mismatched, 0) end
	test.equal(#mismatched.objects, 0, "a mismatched recovered object must not be linked")
	test.equal(mismatched.fellBack[1] and mismatched.fellBack[1].reason,
		"objects were built for x86_64, not aarch64")
end)

test.it("collect recovers a CMake library a Mac names with its version", function()
	const dir = path.join(tmpBase, "staticlib-cmake-dylib")
	const outputDir = path.join(dir, "target", "cmake-dylib")
	const buildDir = path.join(outputDir, "build")
	fs.mkdirAll(path.join(dir, "src"))
	fs.mkdirAll(path.join(buildDir, "lib"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "cmake-dylib", version = "0.1.0", dependencies = {} }))
	fs.write(path.join(dir, "src", "probe.c"), "int probe_value(void) { return 42; }\n")
	const ccArgs = { "-shared", "-o", path.join(outputDir, "libprobe.dylib"), path.join(dir, "src", "probe.c") }
	if jit.os ~= "Windows" then table.insert(ccArgs, 1, "-fPIC") end
	const code, _, stderr = process.exec(toolchain.getCCBin(), ccArgs)
	test.equal(code, 0, "shared library compile failed: " .. tostring(stderr))
	const object = elfHeader(jit.arch == "x64" and 62 or 183)
	fs.write(path.join(buildDir, "CMakeCache.txt"), "CMAKE_BUILD_TYPE:STRING=Release\n")
	fs.write(path.join(buildDir, "probe.o"), object)
	fs.write(path.join(buildDir, "other.o"), object)
	-- libprobe-extra shares the stem and libprobe.dylib is only a symlink: neither is the edge.
	fs.write(path.join(buildDir, "build.ninja"),
		"build lib/libprobe.4.8.0.dylib: C_LINKER probe.o\n\tLINK_LIBRARIES = -framework Foo\n"
		.. "build lib/libprobe-extra.1.dylib: C_LINKER other.o\n\tLINK_LIBRARIES = -lz\n"
		.. "build lib/libprobe.4.dylib lib/libprobe.dylib: CMAKE_SYMLINK_LIBRARY lib/libprobe.4.8.0.dylib\n")

	const pkg = assert(lde.Package.open(dir))
	const files = require("lde-core.package.nativeext").scan(outputDir, {
		exts = { "dylib" },
		rootName = pkg:getName(),
		excludesFor = function() return {} end,
	})
	const collected = require("lde-core.package.staticlib").collect(pkg, files)
	test.equal(collected.fellBack[1] and collected.fellBack[1].reason, nil)
	test.equal(#collected.objects, 1)
	test.equal(path.basename(assert(collected.objects[1])), "probe.o")
	test.truthy(hasArg(collected.libs, "-Wl,-framework,Foo"))
	test.falsy(hasArg(collected.libs, "-lz"), "another library's link line must not leak in")
end)

test.it("collect rejects objects built for another architecture", function()
	const dir = path.join(tmpBase, "staticlib-arch")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "return true")
	fs.write(path.join(dir, "src", "bridge.c"), [[
#ifdef _WIN32
#define EXPORT __declspec(dllexport)
#else
#define EXPORT
#endif
EXPORT int probe_value(void) { return 42; }
]])
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "staticlib-arch",
		version = "0.1.0",
		dependencies = {}
	}))

	const pkg = assert(lde.Package.open(dir))
	const outputDir = path.join(dir, "target", pkg:getName())
	fs.mkdirAll(outputDir)
	const ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
	const artifact = "bridge." .. ext
	const cc = toolchain.getCCBin()
	const ccArgs = { "-shared", "-o", path.join(outputDir, artifact), path.join(dir, "src", "bridge.c") }
	if jit.os ~= "Windows" then table.insert(ccArgs, 1, "-fPIC") end
	const code, _, stderr = process.exec(cc, ccArgs)
	test.equal(code, 0, "shared library compile failed: " .. tostring(stderr))

	const files = require("lde-core.package.nativeext").scan(outputDir, {
		exts = { ext },
		rootName = pkg:getName(),
		excludesFor = function() return {} end,
	})
	const staticlib = require("lde-core.package.staticlib")
	const object = path.join(dir, "probe.o")

	-- A plain cross triple, not Android (whose compiler lookup needs an NDK), and put back however
	-- the checks end: a target left set turns every later test in the file into a cross build.
	const previousTarget = toolchain.getTarget()
	toolchain.setTarget(assert(sea.getTarget("linux-aarch64")))

	local reasons = {}
	const checkedOk, checkErr = pcall(function()
		-- Mismatched ELF (x86_64), Mach-O (x86_64) and COFF (x86_64).
		local mismatches = {
			elfHeader(62),
			machOHeader(0x01000007),
			"\100\134",
		}
		for mismatchIndex, content in ipairs(mismatches) do
			fs.write(object, content)
			staticlib.writeMeta(outputDir, artifact, { objects = { object }, libs = {}, libdirs = {} })
			const collected = staticlib.collect(pkg, files)
			reasons[mismatchIndex] = collected.fellBack[1] and collected.fellBack[1].reason
			test.equal(#collected.objects, 0, "a mismatched object must not be linked")
			test.equal(#collected.shared, 1, "a mismatched object must fall back to embedding")
		end

		-- Matching ELF (aarch64), Mach-O (aarch64) and COFF (aarch64).
		local matches = {
			elfHeader(183),
			machOHeader(0x0100000C),
			"\100\170",
		}
		for matchIndex = 1, #matches do
			fs.write(object, matches[matchIndex])
			staticlib.writeMeta(outputDir, artifact, { objects = { object }, libs = {}, libdirs = {} })
			const collected = staticlib.collect(pkg, files)
			test.equal(#collected.fellBack, 0,
				"a matching object must be used: " .. tostring(collected.fellBack[1] and collected.fellBack[1].reason))
			test.equal(#collected.objects, 1)
		end
	end)

	toolchain.setTarget(previousTarget)
	if not checkedOk then error(checkErr, 0) end

	for reasonIndex, reason in ipairs(reasons) do
		test.includes(reason or "", "x86_64")
		test.includes(reason or "", "aarch64")
		if reasonIndex == 1 then
			test.equal(reason, "objects were built for x86_64, not aarch64")
		end
	end
end)

test.it("build script sees the host target natively via build.target and build:cc()", function()
	local dir = path.join(tmpBase, "ldebuild-target")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return true')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-target",
		version = "0.1.0",
		dependencies = {}
	}))

	-- build.target is the compiler's dumpmachine triple; build:cc() runs the
	-- resolved compiler (a -dumpmachine query needs no toolchain).
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
local out = build:cc({ "-dumpmachine" })
assert(build.target ~= nil and build.target ~= "", "build.target must be set")
assert(out ~= nil and out ~= "", "cc -dumpmachine must output")
build:write("target.txt", build.target .. "\n" .. out)
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())
	local ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)

	local content = fs.read(path.join(outputDir, "target.txt")) or ""
	local triple = content:match("^([^\n]*)")
	test.truthy(triple and triple ~= "", "build.target should be a non-empty triple")
	-- The dumpmachine output should match the reported target.
	test.includes(content, triple or "", "cc -dumpmachine should agree with build.target")
end)

test.it("build script lde-build instance has correct outDir matching LDE_OUTPUT_DIR", function()
	local dir = path.join(tmpBase, "ldebuild-outdir")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return true')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-outdir",
		version = "0.1.0",
		dependencies = {}
	}))

	-- build.lua that checks outDir matches LDE_OUTPUT_DIR
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
local outputDir = os.getenv("LDE_OUTPUT_DIR")
assert(build.outDir == outputDir,
"outDir mismatch: got " .. tostring(build.outDir) .. " expected " .. tostring(outputDir))
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())
	local ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)
end)

test.it("build script build:dependency returns a dependency's target dir and rejects others", function()
	const depDir = path.join(tmpBase, "ldebuild-dep")
	fs.mkdir(depDir)
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = "ldebuild-dep",
		version = "0.1.0",
		dependencies = {}
	}))

	local dir = path.join(tmpBase, "ldebuild-deps")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return true')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-deps",
		version = "0.1.0",
		dependencies = {
			dep = { path = depDir },
			off = { path = depDir, optional = true },
		}
	}))

	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
local dep = build:dependency("dep")
local modulesDir = os.getenv("LDE_OUTPUT_DIR"):match("^(.*)[/\\][^/\\]+$")
assert(dep == modulesDir .. "/dep" or dep == modulesDir .. "\\dep",
	"unexpected dependency dir: " .. dep)

local ok, err = pcall(function() build:dependency("off") end)
assert(not ok and tostring(err):find("is not a dependency of ldebuild-deps", 1, true), tostring(err))

local ok2, err2 = pcall(function() build:dependency("missing") end)
assert(not ok2 and tostring(err2):find("is not a dependency of ldebuild-deps", 1, true), tostring(err2))

build:write("deps.txt", dep)
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())
	local ok = pkg:build(outputDir)
	test.truthy(ok)
	test.equal(fs.read(path.join(outputDir, "deps.txt")), path.join(dir, "target", "dep"))
end)

test.it("build script lde-build fetch, write, sh, and read methods work", function()
	local dir = path.join(tmpBase, "ldebuild-methods")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return true')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "ldebuild-methods",
		version = "0.1.0",
		dependencies = {}
	}))

	-- build.lua that exercises fetch, write, sh, and read
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")

-- write and read
build:write("hello.txt", "world")
local content = build:read("hello.txt")
assert(content == "world", "read/write mismatch: " .. content)

-- sh should work (echo is available everywhere)
build:sh("echo hello > " .. build.outDir .. "/shell.txt")
local shellContent = build:read("shell.txt")
assert(shellContent:match("hello"), "sh/read mismatch: " .. shellContent)
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())
	local ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)

	-- Verify end result
	test.equal(fs.read(path.join(outputDir, "hello.txt")), "world")
	test.truthy(assert(fs.read(path.join(outputDir, "shell.txt"))):match("hello"))
end)

test.it("build script lde-build scan lists files recursively and filters by glob", function()
	local dir = makePackageWithSrc("ldebuild-scan", {
		["init.lua"] = "return true",
		["assets/README.md"] = "readme",
		["assets/font.qoi"] = "font",
		["assets/icons/a.qoi"] = "a",
		["assets/icons/deep/b.qoi"] = "b",
	})

	-- Paths are compared with "/" so the expectations hold on Windows too; the
	-- results come back relative to the output dir and are read back verbatim.
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")

local function normalize(list)
	local out = {}
	for i, file in ipairs(list) do out[i] = file:gsub("\\", "/") end
	table.sort(out)
	return out
end

local all = normalize(build:scan("assets"))
local qoi = normalize(build:scan("assets", "**/*.qoi"))
local topLevel = normalize(build:scan("assets", "*.qoi"))

-- Scanning the output dir itself keeps paths relative to it: no "./" prefix,
-- and the same file a scoped scan reports under the same outDir-relative name.
local root = normalize(build:scan("."))
local inRoot = {}
for _, file in ipairs(root) do
	inRoot[file] = true
	assert(file:sub(1, 2) ~= "./", "scan(\".\") must not prefix paths: " .. file)
end
assert(inRoot["init.lua"], "scan(\".\") must list init.lua")
assert(inRoot["assets/font.qoi"], "scan(\".\") must list nested files")

build:write("scan.txt", table.concat({
	"all=" .. table.concat(all, ","),
	"qoi=" .. table.concat(qoi, ","),
	"top=" .. table.concat(topLevel, ","),
	"missing=" .. #build:scan("nope"),
	"roundtrip=" .. build:read(all[1]),
}, "\n"))
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())
	local ok, err = pkg:runBuildScript(outputDir)
	test.truthy(ok, err)

	test.equal(fs.read(path.join(outputDir, "scan.txt")), table.concat({
		"all=assets/README.md,assets/font.qoi,assets/icons/a.qoi,assets/icons/deep/b.qoi",
		"qoi=assets/font.qoi,assets/icons/a.qoi,assets/icons/deep/b.qoi",
		"top=assets/font.qoi",
		"missing=0",
		"roundtrip=readme",
	}, "\n"))
end)

test.it("build failure writes captured output to a temp log and reports its path", function()
	local dir = makePackageWithSrc("build-fail-log", {
		["init.lua"] = 'return true'
	})
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
build:sh("echo first-line")
print("guest line")
build:sh("echo last-line && exit 7")
]])

	local pkg = assert(lde.Package.open(dir))
	local outputDir = path.join(dir, "target", pkg:getName())

	-- Compact mode (not verbose): output is captured, the failing build must
	-- raise an error that points at the temp log containing everything.
	local oldVerbose, oldQuiet = lde.isVerbose, lde.isQuiet
	lde.isVerbose, lde.isQuiet = false, false
	local ok, err = pcall(function() pkg:build(outputDir) end)
	lde.isVerbose, lde.isQuiet = oldVerbose, oldQuiet

	test.falsy(ok, "build must fail")
	local msg = lde.error.message(err)
	local logPath = msg:match("Full build output at (%S+)")
	test.truthy(logPath, "error must point at the log file: " .. msg)
	-- The full captured output is printed in the error itself.
	test.includes(msg, "first-line")
	test.includes(msg, "guest line")
	test.includes(msg, "last-line")
	local content = fs.read(logPath --[[@as string]])
	test.includes(content or "", "first-line")
	test.includes(content or "", "guest line")
	test.includes(content or "", "last-line")
	fs.delete(logPath --[[@as string]])
end)

test.it("buildLog.pathFor is deterministic and lives under the temp dir", function()
	const buildLog = require("lde-core.util.build-log")
	local p1 = buildLog.pathFor("/tmp/example/target/curl-sys")
	const p2 = buildLog.pathFor("/tmp/example/target/curl-sys")
	test.equal(p1, p2)
	test.truthy(p1:find("lde%-build%-curl%-sys%-"))
	local tmp = jit.os == "Windows" and (os.getenv("TEMP") or os.getenv("TMP")) or (os.getenv("TMPDIR") or "/tmp")
	test.truthy(p1:find(tmp, 1, true), "log must live under the temp dir: " .. p1)
end)

test.it("rockspec: make build.variables are substituted and passed to make", function()
	local dir = path.join(tmpBase, "make-vars-rock")
	fs.mkdir(dir)
	-- Makefile that writes MY_INCDIR to built.txt on build, then copies it on install.
	-- install must NOT depend on build (a phony dep would re-run build with install's vars,
	-- overwriting built.txt with an empty MY_INCDIR since it only appears in build.variables).
	fs.write(path.join(dir, "Makefile"), [[
build:
	echo "$(MY_INCDIR)" > hasBuilt.txt

install:
	mkdir -p $(MY_LIBDIR)
	cp hasBuilt.txt $(MY_LIBDIR)/vars.txt
	mkdir -p $(PREFIX)/bin
	echo "#!/bin/sh" > $(PREFIX)/bin/myprog
	chmod 755 $(PREFIX)/bin/myprog
]])
	fs.write(path.join(dir, "make-vars-1.0-1.rockspec"), [[
package = "make-vars"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "make",
  variables     = { MY_INCDIR = "$(LUA_INCDIR)" },
  install_variables = { MY_LIBDIR = "$(LUADIR)", PREFIX = "$(PREFIX)" },
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "make-vars")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- vars.txt must exist in modulesDir (= target/)
	local modulesDir = path.join(dir, "target")
	test.truthy(fs.exists(path.join(modulesDir, "vars.txt")))

	-- vars.txt must contain the LuaJIT include path (substituted from $(LUA_INCDIR))
	local content = fs.read(path.join(modulesDir, "vars.txt")) or ""
	test.truthy(content:find("luajit", 1, true) or content:find("include", 1, true))

	-- myprog binary must be promoted from target/bin/ into target/make-vars/
	test.truthy(fs.exists(path.join(outputDir, "myprog")))

	-- readConfig must discover the promoted bin
	local cfg = pkg:readConfig()
	test.equal(cfg.bin, "myprog")
end)

test.it("rockspec: make build.variables also reach the install pass", function()
	-- Regression: LuaRocks merges build.variables into install_variables, so a
	-- Makefile install target reading a variable declared only in
	-- build.variables still gets it. lgi is the motivating rock: its rockspec
	-- declares LUA_LIBDIR/LUA_SHAREDIR in variables only, and without the merge
	-- `make install` falls back to the Makefile defaults — the shared Lua files
	-- land in target/share/lua/5.1/ and the C module is written into the LuaJIT
	-- prefix instead of the package's module dir, so require("lgi") never finds
	-- it even though the build reports success.
	local dir = path.join(tmpBase, "make-install-vars-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "Makefile"), [[
build:
	@true

install:
	mkdir -p $(MY_LIBDIR)
	echo "$(MY_INCDIR)" > $(MY_LIBDIR)/install-vars.txt
]])
	fs.write(path.join(dir, "make-install-vars-1.0-1.rockspec"), [[
package = "make-install-vars"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "make",
  variables = { MY_INCDIR = "$(LUA_INCDIR)" },
  install_variables = { MY_LIBDIR = "$(LUADIR)" },
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "make-install-vars")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- MY_INCDIR comes from build.variables, MY_LIBDIR from install_variables:
	-- the install pass must see both.
	local content = fs.read(path.join(dir, "target", "install-vars.txt")) or ""
	test.includes(content, "include", "install pass must see build.variables")
end)

test.it("rockspec: standard make variables do not suppress Makefile assignments", function()
	-- Regression: lde forced every standard rock variable onto make's command
	-- line. A command-line assignment suppresses the Makefile's own assignments,
	-- `+=` included, so lgi's darwin-only
	-- `CFLAGS += -DGOBJECT_INTROSPECTION_LIBDIR=...` was silently dropped and
	-- core.c failed to compile. LuaRocks passes these variables only when a
	-- rockspec asks for them; lde exports them through the environment instead,
	-- so Makefiles that never mention them still resolve them while the Makefile
	-- keeps the last word.
	local dir = path.join(tmpBase, "make-env-vars-rock")
	fs.mkdir(dir)
	fs.write(path.join(dir, "Makefile"), [[
CFLAGS += -DFROM_MAKEFILE

build:
	@echo "incdir=$(LUA_INCDIR)" > env-vars.txt
	@echo "cflags=$(CFLAGS)" >> env-vars.txt

install:
	@true
]])
	fs.write(path.join(dir, "make-env-vars-1.0-1.rockspec"), [[
package = "make-env-vars"
version = "1.0-1"
source = { url = "https://example.com" }
build = { type = "make" }
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "make-env-vars")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	local out = fs.read(path.join(dir, "env-vars.txt")) or ""
	-- The standard variable still reaches make (as an environment default)...
	test.includes(out, "include", "LUA_INCDIR must still resolve for the Makefile")
	-- ...and the Makefile's own `CFLAGS +=` still applies on top of lde's value.
	const expectedCFlags = jit.os == "Windows" and "cflags=-DFROM_MAKEFILE" or "cflags=-fPIC -DFROM_MAKEFILE"
	test.includes(out, expectedCFlags, "Makefile CFLAGS += must not be suppressed")
end)

test.it("rockspec: command build exports resolved vars even when the rockspec never references them", function()
	-- Regression: lyaml's luke build reads CC/CFLAGS/LUA_INCDIR from the
	-- process environment (LuaRocks' execute() sets the rock variables around
	-- command builds), but lde's command branch only substituted $(VAR) in the
	-- command string. A rockspec whose build_command never mentions $(CC) must
	-- still see the resolved compiler (and the other standard vars) in the
	-- subprocess environment — otherwise tools like luke fall back to probing
	-- cc/gcc/clang themselves and fail when the first candidate doesn't
	-- compile (macOS).
	local dir = path.join(tmpBase, "command-env-vars-rock")
	fs.mkdir(dir)
	-- build_command/install_command reference only $(LUA); every check reads
	-- the environment. The lde-specific vars (CFLAGS=-fPIC, OBJ_EXTENSION=o,
	-- a luajit include dir) can't come from the ambient environment, so the
	-- assertions only pass when lde actually exports them.
	fs.write(path.join(dir, "check-env.lua"), [[
local cc, cflags, obj = os.getenv("CC"), os.getenv("CFLAGS"), os.getenv("OBJ_EXTENSION")
local lua = os.getenv("LUA_INCDIR")
local ok = cc ~= nil and cc ~= "" and obj == "o" and lua ~= nil and lua:find("include$") ~= nil
local f = assert(io.open("cmd-env-vars.txt", "w"))
f:write("cc=[", cc, "]\ncflags=[", cflags, "]\nobj=[", obj, "]\n")
f:close()
assert(ok, "not all environment variables were exported")
]])
	fs.write(path.join(dir, "cmd-env-vars-1.0-1.rockspec"), [[
package = "cmd-env-vars"
version = "1.0-1"
source = { url = "https://example.com" }
build = {
  type = "command",
  build_command = '$(LUA) check-env.lua',
  install_command = '$(LUA) -e "assert(os.getenv(\'CC\') ~= nil and os.getenv(\'CC\') ~= \'\', \'CC not exported at install\')"',
}
]])

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil

	local outputDir = path.join(dir, "target", "cmd-env-vars")
	local ok, berr = pkg:runBuildScript(outputDir)
	test.truthy(ok, berr)

	-- Assert the exported values directly: Windows exports no -fPIC (MSVC clang
	-- rejects it, MinGW ignores it) while POSIX needs it for shared objects.
	const out = fs.read(path.join(dir, "cmd-env-vars.txt")) or ""
	test.includes(out, "cc=[", "CC must be exported")
	test.includes(out, "obj=[o]", "OBJ_EXTENSION must be exported")
	test.includes(out, jit.os == "Windows" and "cflags=[]" or "cflags=[-fPIC]", "CFLAGS must be exported")
end)

test.it("rockspec: make bin guess skips modules and dotfiles", function()
	-- LuaRocks' make/cmake rocks may install a CLI without declaring
	-- install.bin, so lde guesses one from the package target dir. Modules live
	-- in that same dir, and taking one of them made `lde x rocks:lgi` load a
	-- native module as Lua source (whichever file readdir returned first) — or
	-- announced a library as runnable.
	local dir = path.join(tmpBase, "bin-guess-rock")
	local outDir = path.join(dir, "target", "bin-guess")
	fs.mkdirAll(outDir)

	fs.write(path.join(dir, "bin-guess-1.0.0-1.rockspec"), [[
package = "bin-guess"
version = "1.0.0-1"
source = { url = "git://example.com/bin-guess" }
build = { type = "make" }
]])
	fs.write(path.join(outDir, ".lde-built"), "")
	fs.write(path.join(outDir, "class.lua"), "return {}")
	fs.write(path.join(outDir, "corelgilua51.so"), "not really a module")

	local pkg, err = lde.Package.openRockspec(dir)
	test.truthy(pkg, err) ---@cast pkg -nil
	test.equal(pkg:readConfig().bin, nil, "a module must not be guessed as the binary")

	-- An extensionless program (what a Makefile install promotes) still counts.
	fs.write(path.join(outDir, "mytool"), "#!/bin/sh\necho hi\n")
	test.equal(pkg:readConfig().bin, "mytool")
end)

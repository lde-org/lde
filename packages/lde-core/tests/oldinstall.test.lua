local test = require("lde-test")

const lde = require("tests.lib.legacy")
const archiveCache = require("lde-core.fetch.archive")
const toolchain = require("lde-core.native.toolchain")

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
		if entry.name:find(".lock", 1, true) then held[#held + 1] = entry.name end
	end
	test.equal(#held, 0, "locks left behind: " .. table.concat(held, ", "))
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


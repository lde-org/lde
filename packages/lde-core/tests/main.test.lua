const test = require("lde-test")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")

const lde = require("tests.lib.legacy")
const gitCache = require("lde-core.fetch.git")

local tmpBase = path.join(env.tmpdir(), "lde-main-tests")

-- Clean up from any previous test run
fs.rmdir(tmpBase)

--
-- runtime.executeFile
--

test.it("end-to-end: init, build, and verify package structure", function()
	fs.mkdir(tmpBase)
	local dir = path.join(tmpBase, "e2e-project")
	fs.mkdir(dir)

	local pkg = lde.Package.init(dir)
	test.truthy(pkg)
	test.equal(pkg:getName(), "e2e-project")

	fs.mkdir(pkg:getModulesDir())
	pkg:build()

	test.truthy(fs.exists(pkg:getTargetDir()))
end)

--
-- cwd behavior
--

test.it("build.lua: cwd is the package directory, not the destination", function()
	fs.mkdir(tmpBase)
	local dir = path.join(tmpBase, "cwd-build-test")
	fs.mkdir(dir)

	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "cwd-build-test",
		version = "0.1.0",
		dependencies = {}
	}))

	local srcDir = path.join(dir, "src")
	fs.mkdir(srcDir)
	fs.write(path.join(srcDir, "init.lua"), 'return true')
	-- build.lua writes a sentinel file relative to cwd
	fs.write(path.join(dir, "build.lua"), [[
		local f = assert(io.open("build-cwd-sentinel.txt", "w"))
		f:close()
	]])

	local pkg = assert(lde.Package.open(dir))
	pkg:build()

	-- sentinel should be in the package dir, not the destination (target/cwd-build-test/)
	test.truthy(fs.exists(path.join(dir, "build-cwd-sentinel.txt")))
	test.falsy(fs.exists(path.join(dir, "target", "cwd-build-test", "build-cwd-sentinel.txt")))
end)

--
-- pkg:runFile with explicit file path
--

test.it("git dep: installs root package, not a sub-package, when repo has lde.json at root and in subdirs", function()
	fs.mkdir(tmpBase)

	-- Simulate a cloned git repo that has lde.json at root AND in subdirectories.
	-- This reproduces the bug where the sub-package (e.g. "ansi") was installed
	-- instead of the root package (e.g. "lde-test").
	--
	-- We pre-populate the real git cache dir so getOrInitGitRepo skips cloning.
	-- Pinning a fake commit in the dep skips the getCommitHash call entirely,
	-- keeping the test self-contained (no real git repo needed).
	const fakeCommit = "abc1234567890abcdef1234567890abcdef123456"
	local repoDir = gitCache.getGitRepoDir("my-root-pkg", fakeCommit)
	fs.rmdir(repoDir)
	gitCache.markGitRepoCached(repoDir)

	-- Root lde.json
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = "my-root-pkg",
		version = "1.0.0",
		dependencies = {}
	}))
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), "return {}")

	-- Subdirectory packages (these would be found first by fs.scan's "**/" pattern)
	local subDir = path.join(repoDir, "packages", "ansi")
	fs.mkdir(path.join(repoDir, "packages"))
	fs.mkdir(subDir)
	fs.write(path.join(subDir, "lde.json"), json.encode({
		name = "ansi",
		version = "0.1.0",
		dependencies = {}
	}))
	fs.mkdir(path.join(subDir, "src"))
	fs.write(path.join(subDir, "src", "init.lua"), "return {}")

	-- App that depends on the root package via git (commit pinned so getCommitHash is skipped)
	local appDir = path.join(tmpBase, "git-dep-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), "return {}")
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "git-dep-app",
		version = "0.1.0",
		dependencies = {
			["my-root-pkg"] = { git = "https://example.com/my-root-pkg.git", commit = fakeCommit }
		}
	}))

	local app = lde.Package.open(appDir) ---@cast app -nil
	app:installDependencies()

	-- Should install "my-root-pkg", NOT "ansi"
	test.truthy(fs.exists(path.join(appDir, "target", "my-root-pkg")))
	test.falsy(fs.exists(path.join(appDir, "target", "ansi")))

	fs.rmdir(repoDir)
end)

test.it("end-to-end: package with dependency can install and build", function()
	fs.mkdir(tmpBase)

	local libDir = path.join(tmpBase, "e2e-lib")
	fs.mkdir(libDir)
	fs.mkdir(path.join(libDir, "src"))
	fs.write(path.join(libDir, "src", "init.lua"), 'return { greet = function() return "hi" end }')
	fs.write(path.join(libDir, "lde.json"), json.encode({
		name = "e2e-lib",
		version = "0.1.0",
		dependencies = {}
	}))

	local appDir = path.join(tmpBase, "e2e-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), 'local lib = require("e2e-lib"); return lib.greet()')
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "e2e-app",
		version = "0.1.0",
		dependencies = {
			["e2e-lib"] = { path = "../e2e-lib" }
		}
	}))

	local app = lde.Package.open(appDir)
	test.truthy(app) ---@cast app -nil

	app:installDependencies()
	app:build()

	test.truthy(fs.exists(path.join(appDir, "target", "e2e-lib", "init.lua")))
	test.truthy(fs.exists(path.join(appDir, "target", "e2e-app")))
end)

test.it("installDependencies: errors when two deps share a name but have different sources", function()
	fs.mkdir(tmpBase)

	-- Two physically different packages both named "shared-lib"
	local libDirA = path.join(tmpBase, "conflict-lib-a")
	const libDirB = path.join(tmpBase, "conflict-lib-b")
	for _, dir in ipairs({ libDirA, libDirB }) do
		fs.mkdir(dir)
		fs.mkdir(path.join(dir, "src"))
		fs.write(path.join(dir, "src", "init.lua"), "return {}")
		fs.write(path.join(dir, "lde.json"), json.encode({
			name = "shared-lib",
			version = "0.1.0",
			dependencies = {}
		}))
	end

	-- Middle package depends on lib-a's "shared-lib"
	local middleDir = path.join(tmpBase, "conflict-middle")
	fs.mkdir(middleDir)
	fs.mkdir(path.join(middleDir, "src"))
	fs.write(path.join(middleDir, "src", "init.lua"), "return {}")
	fs.write(path.join(middleDir, "lde.json"), json.encode({
		name = "conflict-middle",
		version = "0.1.0",
		dependencies = {
			["shared-lib"] = { path = "../conflict-lib-a" }
		}
	}))

	-- Root depends on middle (which pulls in lib-a) AND directly on lib-b under the same name
	local rootDir = path.join(tmpBase, "conflict-root")
	fs.mkdir(rootDir)
	fs.mkdir(path.join(rootDir, "src"))
	fs.write(path.join(rootDir, "src", "init.lua"), "return {}")
	fs.write(path.join(rootDir, "lde.json"), json.encode({
		name = "conflict-root",
		version = "0.1.0",
		dependencies = {
			["conflict-middle"] = { path = "../conflict-middle" },
			["shared-lib"]      = { path = "../conflict-lib-b" }
		}
	}))

	local root = lde.Package.open(rootDir) ---@cast root -nil
	local ok, err = pcall(function() root:installDependencies() end)
	test.falsy(ok)
	test.includes(tostring(err), "shared-lib")
end)

test.it("installDependencies: writes a single flat lockfile containing all transitive deps", function()
	fs.mkdir(tmpBase)

	-- Deep dep (no dependencies)
	local deepDir = path.join(tmpBase, "flat-lock-deep")
	fs.mkdir(deepDir)
	fs.mkdir(path.join(deepDir, "src"))
	fs.write(path.join(deepDir, "src", "init.lua"), "return {}")
	fs.write(path.join(deepDir, "lde.json"), json.encode({
		name = "flat-lock-deep",
		version = "0.1.0",
		dependencies = {}
	}))

	-- Middle dep depends on deep
	local middleDir = path.join(tmpBase, "flat-lock-middle")
	fs.mkdir(middleDir)
	fs.mkdir(path.join(middleDir, "src"))
	fs.write(path.join(middleDir, "src", "init.lua"), "return {}")
	fs.write(path.join(middleDir, "lde.json"), json.encode({
		name = "flat-lock-middle",
		version = "0.1.0",
		dependencies = {
			["flat-lock-deep"] = { path = "../flat-lock-deep" }
		}
	}))

	-- Root depends only on middle
	local rootDir = path.join(tmpBase, "flat-lock-root")
	fs.mkdir(rootDir)
	fs.mkdir(path.join(rootDir, "src"))
	fs.write(path.join(rootDir, "src", "init.lua"), "return {}")
	fs.write(path.join(rootDir, "lde.json"), json.encode({
		name = "flat-lock-root",
		version = "0.1.0",
		dependencies = {
			["flat-lock-middle"] = { path = "../flat-lock-middle" }
		}
	}))

	local root = lde.Package.open(rootDir) ---@cast root -nil
	root:installDependencies()

	-- Root lockfile must contain both middle AND deep
	local lockfile = root:readLockfile()
	test.truthy(lockfile) ---@cast lockfile -nil
	test.truthy(lockfile:getDependency("flat-lock-middle"))
	test.truthy(lockfile:getDependency("flat-lock-deep"))

	-- No lockfile should have been written inside the middle dep
	test.falsy(lde.Lockfile.open(path.join(middleDir, "lde.lock")))
end)

test.it("installDependencies: ignores sub-package lockfiles during transitive resolution", function()
	fs.mkdir(tmpBase)

	-- A deep package that actually exists and will be the real transitive dep
	local deepA = path.join(tmpBase, "ignore-lockfile-deep-a")
	fs.mkdir(deepA)
	fs.mkdir(path.join(deepA, "src"))
	fs.write(path.join(deepA, "src", "init.lua"), "return { name = 'deep-a' }")
	fs.write(path.join(deepA, "lde.json"), json.encode({
		name = "ignore-lockfile-deep-a",
		version = "0.1.0",
		dependencies = {}
	}))

	-- Middle package: lde.json says deep-a, but it has a stale lde.lock referencing deep-b (nonexistent)
	local middleDir = path.join(tmpBase, "ignore-lockfile-middle")
	fs.mkdir(middleDir)
	fs.mkdir(path.join(middleDir, "src"))
	fs.write(path.join(middleDir, "src", "init.lua"), "return {}")
	fs.write(path.join(middleDir, "lde.json"), json.encode({
		name = "ignore-lockfile-middle",
		version = "0.1.0",
		dependencies = {
			["ignore-lockfile-deep-a"] = { path = "../ignore-lockfile-deep-a" }
		}
	}))
	-- Write a stale lockfile in the middle that points to a nonexistent deep-b
	-- If this lockfile were consulted, install would fail trying to resolve deep-b
	fs.write(path.join(middleDir, "lde.lock"), json.encode({
		version = "1",
		dependencies = {
			["ignore-lockfile-deep-b"] = { path = path.join(tmpBase, "ignore-lockfile-deep-b") }
		}
	}))

	-- Root depends only on middle
	local rootDir = path.join(tmpBase, "ignore-lockfile-root")
	fs.mkdir(rootDir)
	fs.mkdir(path.join(rootDir, "src"))
	fs.write(path.join(rootDir, "src", "init.lua"), "return {}")
	fs.write(path.join(rootDir, "lde.json"), json.encode({
		name = "ignore-lockfile-root",
		version = "0.1.0",
		dependencies = {
			["ignore-lockfile-middle"] = { path = "../ignore-lockfile-middle" }
		}
	}))

	local root = lde.Package.open(rootDir) ---@cast root -nil
	root:installDependencies()

	-- Root lockfile must contain deep-a (from lde.json), NOT deep-b (from stale lockfile)
	local lockfile = root:readLockfile()
	test.truthy(lockfile) ---@cast lockfile -nil
	test.truthy(lockfile:getDependency("ignore-lockfile-deep-a"))
	test.falsy(lockfile:getDependency("ignore-lockfile-deep-b"))
end)

-- It's undefined behavior for lde specifically to rely on transitive deps.
-- But regardless need to ensure it works at runtime for the actual dependencies that will use it.
test.it("transitive dep: util is resolvable as a dependency of lde-core", function()
	const util = require("util")
	test.truthy(util)
	test.truthy(util.dedent)
end)


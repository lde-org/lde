-- API-level tests for dependency updates (lde-core.package.update). The CLI
-- `lde update` flow is covered in packages/lde/tests/commands.test.lua; these
-- exercise updateDependencies directly, including the git re-pin path (offline
-- via a local repo) and the path-dep skip.
const test = require("lde-test")

const lde = require("tests.lib.legacy")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")
const process = require("process")

local tmpBase = path.join(env.tmpdir(), "lde-update-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

---@param name string
---@param deps table?
local function makeApp(name, deps)
	local dir = path.join(tmpBase, name)
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return true')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = deps or {}
	}))
	return dir
end

---@param name string
local function makeLocalGitRepo(name)
	local repoDir = path.join(tmpBase, name .. "-repo")
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "' .. name .. '"')
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = {}
	}))

	assert(process.exec("git", { "init", "-q" }, { cwd = repoDir }), "git init failed")
	process.exec("git", { "add", "-A" }, { cwd = repoDir })
	local code = process.exec(
		"git", { "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "init" },
		{ cwd = repoDir })
	assert(code == 0, "git commit failed: " .. tostring(code))
	return repoDir
end

--- The commit a repo's HEAD points at, trailing newline trimmed.
---@param repoDir string
local function gitHead(repoDir)
	const _, stdout =  process.exec("git", { "rev-parse", "HEAD" }, { cwd = repoDir })
	return ((stdout or ""):gsub("%s+$", ""))
end

--- Append a file + commit to a local repo (moving its HEAD forward).
---@param repoDir string
---@param file string
---@param content string
local function commitMore(repoDir, file, content)
	fs.write(path.join(repoDir, file), content)
	process.exec("git", { "add", "-A" }, { cwd = repoDir })
	local code = process.exec(
		"git", { "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "more" },
		{ cwd = repoDir })
	assert(code == 0, "second commit failed: " .. tostring(code))
end

test.it("updateDependencies skips path dependencies", function()
	local dir = makeApp("update-skip", {
		mylib = { path = "../mylib" }
	})
	local pkg = assert(lde.Package.open(dir))
	local results = pkg:updateDependencies()

	test.equal(results.mylib.updated, false)
	test.includes(results.mylib.message, "skipped")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("updateDependencies reports already up to date for a git dep at HEAD", function()
	local repoDir = makeLocalGitRepo("update-head")
	local dir = makeApp("update-head-app", {
		["update-head"] = { git = repoDir }
	})
	local pkg = assert(lde.Package.open(dir))
	pkg:installDependencies()

	local results = pkg:updateDependencies()
	test.equal(results["update-head"].updated, false)
	test.includes(results["update-head"].message, "already up to date")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("updateDependencies re-pins a git dep when the upstream moves", function()
	local repoDir = makeLocalGitRepo("update-move")
	local dir = makeApp("update-move-app", {
		["update-move"] = { git = repoDir }
	})
	local pkg = assert(lde.Package.open(dir))
	pkg:installDependencies()
	local lockfile = assert(pkg:readLockfile())
	local dep = assert(lockfile:getDependency("update-move"))
	local before = dep.commit

	-- The repo moves forward; updateDependencies must pin the new commit in the
	-- lockfile (and only the lockfile — getDependencies reports from it).
	fs.write(path.join(repoDir, "src", "extra.lua"), 'return "v2"')
	process.exec("git", { "add", "-A" }, { cwd = repoDir })
	local code = process.exec(
		"git", { "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "more" },
		{ cwd = repoDir })
	assert(code == 0, "second commit failed")

	local results = pkg:updateDependencies()
	test.equal(results["update-move"].updated, true)
	test.includes(results["update-move"].message, "→")

	local afterLockfile = assert(pkg:readLockfile())
	const afterDep = assert(afterLockfile:getDependency("update-move"))
	const after = afterDep.commit
	test.truthy(after ~= before, "lockfile commit must move to the new HEAD")

	-- A fresh install from the updated lockfile materializes the new content.
	pkg:installDependencies()
	test.truthy(fs.exists(path.join(dir, "target", "update-move", "extra.lua")),
		"updated commit must be installed")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("updateDependencies leaves a git dep pinned by commit in lde.json alone", function()
	local repoDir = makeLocalGitRepo("update-pinned")
	local pinned = gitHead(repoDir)
	local dir = makeApp("update-pinned-app", {
		["update-pinned"] = { git = repoDir, commit = pinned }
	})
	local pkg = assert(lde.Package.open(dir))
	pkg:installDependencies()

	-- The upstream moves: an explicit commit in lde.json is a pin, so update
	-- must not move the lockfile past it.
	commitMore(repoDir, "src/v2.lua", 'return "v2"')

	local results = pkg:updateDependencies()
	test.equal(results["update-pinned"].updated, false)
	test.includes(results["update-pinned"].message, "pinned")
	local pinnedLockfile = assert(pkg:readLockfile())
	local pinnedDep = assert(pinnedLockfile:getDependency("update-pinned"))
	test.equal(pinnedDep.commit, pinned,
		"a lde.json commit pin must survive update")

	-- And the next install still materializes the pinned commit.
	pkg:installDependencies()
	test.falsy(fs.exists(path.join(dir, "target", "update-pinned", "v2.lua")),
		"a pinned commit must not be replaced by the new HEAD")
	local repinnedLockfile = assert(pkg:readLockfile())
	local repinnedDep = assert(repinnedLockfile:getDependency("update-pinned"))
	test.equal(repinnedDep.commit, pinned)
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("install re-pins a git dep whose lockfile records a different commit", function()
	local repoDir = makeLocalGitRepo("update-heal")
	local pinned = gitHead(repoDir)
	local dir = makeApp("update-heal-app", {
		["update-heal"] = { git = repoDir, commit = pinned }
	})
	local pkg = assert(lde.Package.open(dir))
	pkg:installDependencies()

	-- A lockfile left behind by an older lde (or an older lde update): it pins
	-- a newer commit than lde.json declares.
	commitMore(repoDir, "src/v2.lua", 'return "v2"')
	const moved = gitHead(repoDir)
	local lockfile = assert(pkg:readLockfile())
	local dep = assert(lockfile:getDependency("update-heal"))
	dep.commit = moved
	lockfile:save()

	-- The manifest is the source of truth: install must go back to the pinned
	-- commit and re-pin the lockfile, never materialize the stray one.
	pkg:installDependencies()
	local healedLockfile = assert(pkg:readLockfile())
	local healedDep = assert(healedLockfile:getDependency("update-heal"))
	test.equal(healedDep.commit, pinned,
		"the lockfile must be re-pinned to the lde.json commit")
	test.falsy(fs.exists(path.join(dir, "target", "update-heal", "v2.lua")),
		"the stray commit must not be installed")
end)

--
-- Registry deps: a version's source can move between versions (per-version
-- git overrides), so the lockfile entry must be cleared when it pins the old
-- source. Fake registry trees keep these offline.
--

---@param treeDir string
---@param portfile table
local function writeFakeRegistry(treeDir, portfile)
	const pkgPath = path.join(treeDir, "registry", "packages", portfile.name .. ".json")
	fs.mkdirAll(path.dirname(pkgPath))
	fs.write(pkgPath, json.encode(portfile))
end

---@param treeDir string
---@param fn fun()
local function withHome(treeDir, fn)
	const saved = env.var("LDE_HOME")
	env.set("LDE_HOME", treeDir)
	local ok, err = pcall(fn)
	env.set("LDE_HOME", saved)
	if not ok then error(err, 0) end
end

const REG_COMMIT = string.rep("a", 40)

test.it("updateDependencies clears a ranged registry lock entry whose git source moved", function()
	const treeDir = path.join(tmpBase, "update-reg-source-tree")
	writeFakeRegistry(treeDir, {
		name = "update-reg-source",
		git = "https://old.example/repo",
		versions = {
			["1.0.0"] = { commit = REG_COMMIT, git = "https://new.example/repo" },
		},
	})

	const dir = makeApp("update-reg-source-app", {
		["update-reg-source"] = { version = "^1.0.0" },
	})
	const pkg = assert(lde.Package.open(dir))
	const lockfile = lde.Lockfile.new(pkg:getLockfilePath(), {
		["update-reg-source"] = { git = "https://old.example/repo", commit = REG_COMMIT },
	})
	lockfile:setManifestHash(lde.Lockfile.manifestHash(pkg:reloadConfig()))
	lockfile:save()

	withHome(treeDir, function()
		const results = pkg:updateDependencies()
		-- Same commit, different repo: the pin is stale and must be dropped so
		-- the next install resolves the version's own git URL.
		test.equal(results["update-reg-source"].updated, true)
		const saved = assert(pkg:readLockfile())
		test.falsy(saved:getDependency("update-reg-source"),
			"the old source must not stay pinned")
	end)
end)

test.it("updateDependencies keeps a registry lock entry whose git source matches", function()
	const treeDir = path.join(tmpBase, "update-reg-same-tree")
	writeFakeRegistry(treeDir, {
		name = "update-reg-same",
		git = "https://new.example/repo",
		versions = { ["1.0.0"] = REG_COMMIT },
	})

	const dir = makeApp("update-reg-same-app", {
		["update-reg-same"] = { version = "^1.0.0" },
	})
	const pkg = assert(lde.Package.open(dir))
	const lockfile = lde.Lockfile.new(pkg:getLockfilePath(), {
		-- Same repo, spelled with .git: not a source change.
		["update-reg-same"] = { git = "https://new.example/repo.git", commit = REG_COMMIT },
	})
	lockfile:setManifestHash(lde.Lockfile.manifestHash(pkg:reloadConfig()))
	lockfile:save()

	withHome(treeDir, function()
		const results = pkg:updateDependencies()
		test.equal(results["update-reg-same"].updated, false)
		test.includes(results["update-reg-same"].message, "already up to date")
		const saved = assert(pkg:readLockfile())
		test.truthy(saved:getDependency("update-reg-same"))
	end)
end)

test.it("updateDependencies clears the lock entry when an exact registry bump changes the source", function()
	const treeDir = path.join(tmpBase, "update-reg-exact-tree")
	writeFakeRegistry(treeDir, {
		name = "update-reg-exact",
		git = "https://old.example/repo",
		versions = {
			["1.0.0"] = REG_COMMIT,
			["1.0.1"] = { commit = string.rep("b", 40), git = "https://new.example/repo" },
		},
	})

	const dir = makeApp("update-reg-exact-app", {
		["update-reg-exact"] = { version = "1.0.0" },
	})
	const pkg = assert(lde.Package.open(dir))
	const lockfile = lde.Lockfile.new(pkg:getLockfilePath(), {
		["update-reg-exact"] = { git = "https://old.example/repo", commit = REG_COMMIT },
	})
	lockfile:setManifestHash(lde.Lockfile.manifestHash(pkg:reloadConfig()))
	lockfile:save()

	withHome(treeDir, function()
		const results = pkg:updateDependencies()
		test.equal(results["update-reg-exact"].updated, true)
		test.includes(results["update-reg-exact"].message, "1.0.1")
		const saved = assert(pkg:readLockfile())
		test.falsy(saved:getDependency("update-reg-exact"),
			"the lock entry still names the previous version's repo")
	end)
end)

test.it("updateDependencies clears a registry lock entry when only the branch moved", function()
	const treeDir = path.join(tmpBase, "update-reg-branch-tree")
	writeFakeRegistry(treeDir, {
		name = "update-reg-branch",
		git = "https://same.example/repo",
		versions = {
			["1.0.0"] = { commit = REG_COMMIT, branch = "next" },
		},
	})

	const dir = makeApp("update-reg-branch-app", {
		["update-reg-branch"] = { version = "^1.0.0" },
	})
	const pkg = assert(lde.Package.open(dir))
	const lockfile = lde.Lockfile.new(pkg:getLockfilePath(), {
		["update-reg-branch"] = {
			git = "https://same.example/repo",
			commit = REG_COMMIT,
			branch = "stable",
		},
	})
	lockfile:setManifestHash(lde.Lockfile.manifestHash(pkg:reloadConfig()))
	lockfile:save()

	withHome(treeDir, function()
		const results = pkg:updateDependencies()
		test.equal(results["update-reg-branch"].updated, true)
		const saved = assert(pkg:readLockfile())
		test.falsy(saved:getDependency("update-reg-branch"),
			"the clone hint must be re-resolved from the version entry")
	end)
end)

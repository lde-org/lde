const test = require("lde-test")

const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")
const process = require("process")

const ldecli = require("tests.lib.ldecli")

local tmpBase = path.join(env.tmpdir(), "lde-add-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

local function makeProject(name)
	local dir = path.join(tmpBase, name)
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), "")
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = {}
	}))
	return dir
end

--- Create a local git repo with one commit, usable as an offline --git source
--- (lsRemote + clone both work on local paths). Returns the repo dir.
---@param name string # repo dir name
---@param pkgName string? # package name in the repo's lde.json (defaults to name)
---@param features table<string, string[]>? # features object for the repo's lde.json
local function makeGitRepo(name, pkgName, features)
	local repoDir = path.join(tmpBase, name)
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "from ' .. name .. '"')
	local config = {
		name = pkgName or name,
		version = "0.1.0",
		dependencies = {}
	}
	if features then config.features = features end
	fs.write(path.join(repoDir, "lde.json"), json.encode(config))
	assert(process.exec("git", { "init", "-q" }, { cwd = repoDir }), "git init failed")
	process.exec("git", { "add", "-A" }, { cwd = repoDir })
	const code = process.exec(
		"git", { "-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "init" },
		{ cwd = repoDir })
	assert(code == 0, "git commit failed: " .. tostring(code))
	return repoDir
end

test.it("lde add rocks:<name> stores dependency without registry prefix", function()
	local dir = makeProject("rocks-prefix-test")
	ldecli({ "add", "rocks:lpeg" }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.falsy(config.dependencies["rocks:lpeg"], "dependency key should not contain 'rocks:' prefix")
	test.truthy(config.dependencies["lpeg"], "dependency should be stored as 'lpeg'")
end)

test.it("lde add gh:owner/repo@version rejects malformed shorthands", function()
	local dir = makeProject("add-shorthand-version-test")
	local ok, out = ldecli({ "add", "gh:foo/bar@1.0.0" }, dir)
	test.falsy(ok)
	test.includes(tostring(out), "Invalid git shorthand")
	test.falsy(fs.exists(path.join(dir, "lde.lock")), "nothing should be written on failure")
end)

test.it("lde add creates dependencies field when config has none", function()
	local dir = makeProject("create-dependencies-test")
	-- makeProject writes a config with dependencies = {}; overwrite it without the key
	-- so we exercise the branch that creates the field from scratch (regression:
	-- plain assignment bypassed json's keyStore and the field was dropped on encode)
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "create-dependencies-test",
		version = "0.1.0"
	}))

	ldecli({ "add", "mylib", "--path", "../mylib" }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.dependencies, "dependencies field should be created")
	test.truthy(config.dependencies["mylib"], "mylib should be in dependencies")
	test.equal(config.dependencies["mylib"].path, "../mylib")
end)

test.it("lde add --path pre-fills features from the dependency's default list", function()
	local depDir = path.join(tmpBase, "defaults-dep")
	fs.mkdirAll(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "init.lua"), "return true")
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = "defaults-dep",
		version = "0.1.0",
		features = {
			default = { "hi", "extra" },
			hi = { "defaults-dep.hi" },
			extra = { "defaults-dep.extra" },
		},
	}))

	local dir = makeProject("add-defaults-test")
	local ok, out = ldecli({ "add", "defaults-dep", "--path", depDir }, dir)
	test.truthy(ok, "lde add failed: " .. tostring(out))

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	local deps = config.dependencies --[[@as table<string, table<string, any>>]]
	local dep = deps["defaults-dep"]
	test.deepEqual(dep.features, { "hi", "extra" })
end)

test.it("lde add --path leaves features out when the dependency has no default list", function()
	local depDir = path.join(tmpBase, "nodefaults-dep")
	fs.mkdirAll(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "init.lua"), "return true")
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = "nodefaults-dep",
		version = "0.1.0",
	}))

	local dir = makeProject("add-nodefaults-test")
	local ok, out = ldecli({ "add", "nodefaults-dep", "--path", depDir }, dir)
	test.truthy(ok, "lde add failed: " .. tostring(out))

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	local deps = config.dependencies --[[@as table<string, table<string, any>>]]
	test.falsy(deps["nodefaults-dep"].features, "no defaults means no features field")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add --git pre-fills features from the fetched manifest", function()
	local repoDir = makeGitRepo("add-defaults-git-repo", "add-defaults-git", {
		default = { "hi" },
		hi = { "add-defaults-git.hi" },
	})

	local dir = makeProject("add-defaults-git-test")
	local ok, out = ldecli({ "add", "add-defaults-git", "--git", repoDir }, dir)
	test.truthy(ok, "lde add failed: " .. tostring(out))

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	local deps = config.dependencies --[[@as table<string, table<string, any>>]]
	test.deepEqual(deps["add-defaults-git"].features, { "hi" })

	-- The manifest came from the installer's cache, not a second fetch: the
	-- source can vanish and sync still materializes the pinned commit.
	fs.rmdir(repoDir)
	local ok2, out2 = ldecli({ "sync" }, dir)
	test.truthy(ok2, "sync failed: " .. tostring(out2))
	test.truthy(fs.exists(path.join(dir, "target", "add-defaults-git", "init.lua")))
end)

test.it("lde add registry dep pre-fills features from its fetched manifest", function()
	local repoDir = makeGitRepo("add-defaults-reg-repo", "add-defaults-reg", {
		default = { "hi" },
		hi = { "add-defaults-reg.hi" },
	})
	const _, head = process.exec("git", { "rev-parse", "HEAD" }, { cwd = repoDir })
	const commit = (head or ""):gsub("%s+$", "")
	test.truthy(commit:match("^%x+$"), "repo must have a commit")

	-- file:///C:/... on Windows: "file://" .. "C:\..." puts the drive letter in the host part.
	local repoUrlPath = repoDir:gsub("\\", "/")
	if repoUrlPath:sub(1, 1) ~= "/" then repoUrlPath = "/" .. repoUrlPath end

	local treeDir = path.join(tmpBase, "add-defaults-reg-tree")
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", "add-defaults-reg.json"), json.encode({
		name = "add-defaults-reg",
		description = "offline test package",
		-- A file URL is not a directory, so add must materialize it the same way
		-- install does instead of reading the working tree.
		git = "file://" .. repoUrlPath,
		branch = "master",
		versions = { ["1.0.0"] = commit },
	}))

	local dir = makeProject("add-defaults-reg-test")
	local ok, out = ldecli({ "--tree", treeDir, "add", "add-defaults-reg" }, dir)
	test.truthy(ok, "lde add failed: " .. tostring(out))

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	local deps = config.dependencies --[[@as table<string, table<string, any>>]]
	test.deepEqual(deps["add-defaults-reg"].features, { "hi" })

	-- The fetch filled the installer's cache: the source can vanish and sync
	-- still materializes the pinned commit.
	fs.rmdir(repoDir)
	local ok2, out2 = ldecli({ "--tree", treeDir, "sync" }, dir)
	test.truthy(ok2, "sync failed: " .. tostring(out2))
	test.truthy(fs.exists(path.join(dir, "target", "add-defaults-reg", "init.lua")))
end)

test.it("lde add --dev --path adds to devDependencies not dependencies", function()
	local dir = makeProject("dev-path-test")
	ldecli({ "add", "mylib", "--dev", "--path", "../mylib" }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.devDependencies, "devDependencies should exist")
	test.truthy(config.devDependencies["mylib"], "mylib should be in devDependencies")
	test.equal(config.devDependencies["mylib"].path, "../mylib")
	test.falsy(config.dependencies?.["mylib"], "mylib should not be in dependencies")
end)

test.it("lde add --dev creates devDependencies if not present in config", function()
	local dir = makeProject("dev-create-test")
	-- makeProject writes a config with no devDependencies key
	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.falsy(config.devDependencies, "devDependencies should not exist initially")

	ldecli({ "add", "mylib", "--dev", "--path", "../mylib" }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	const updated = json.decode(raw) ---@cast updated table<string, any>
	test.truthy(updated.devDependencies, "devDependencies should be created")
	test.truthy(updated.devDependencies["mylib"], "mylib should be in devDependencies")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add --dev --git adds git dep to devDependencies", function()
	local dir = makeProject("dev-git-test")
	local repoDir = makeGitRepo("dev-git-repo")
	ldecli({ "add", "mypkg", "--dev", "--git", repoDir }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.devDependencies, "devDependencies should exist")
	test.truthy(config.devDependencies["mypkg"], "mypkg should be in devDependencies")
	test.equal(config.devDependencies["mypkg"].git, repoDir)
	test.falsy(config.dependencies?.["mypkg"], "mypkg should not be in dependencies")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add --dev --git --branch stores branch in devDependencies", function()
	local dir = makeProject("dev-git-branch-test")
	local repoDir = makeGitRepo("dev-git-branch-repo")
	-- Rename the default branch so the --branch ref actually exists.
	assert(process.exec("git", { "branch", "-m", "main" }, { cwd = repoDir }), "git branch rename failed")
	ldecli({ "add", "mypkg", "--dev", "--git", repoDir, "--branch", "main" }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.devDependencies, "devDependencies should exist")
	local dep = config.devDependencies["mypkg"]
	test.truthy(dep, "mypkg should be in devDependencies")
	test.equal(dep.git, repoDir)
	test.equal(dep.branch, "main")
end)

test.it("lde add --dev does not affect existing dependencies", function()
	local dir = makeProject("dev-isolation-test")
	-- Pre-populate a regular dependency
	ldecli({ "add", "existing", "--path", "../existing" }, dir)

	ldecli({ "add", "devonly", "--dev", "--path", "../devonly" }, dir)

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.dependencies["existing"], "existing dep should still be in dependencies")
	test.falsy(config.dependencies["devonly"], "devonly should not be in dependencies")
	test.truthy(config.devDependencies["devonly"], "devonly should be in devDependencies")
end)

test.it("lde add --dev removes stale lockfile entry", function()
	local dir = makeProject("dev-lockfile-test")
	fs.write(path.join(dir, "lde.lock"), json.encode({
		version = "1",
		dependencies = {
			mydevpkg = { path = "../mydevpkg" }
		}
	}))

	ldecli({ "add", "mydevpkg", "--dev", "--path", "../mydevpkg" }, dir)

	local raw = fs.read(path.join(dir, "lde.lock")) ---@cast raw -nil
	local lock = json.decode(raw) ---@cast lock table<string, any>
	test.falsy(lock.dependencies["mydevpkg"], "stale lockfile entry should be removed after lde add --dev")
end)

test.it("lde add --dev <name> resolves a registry dep into devDependencies", function()
	-- Fully offline: the fake registry's portfile points at a local repo, and
	-- `lde add` only resolves the version — the clone happens later on sync.
	local repoDir = path.join(tmpBase, "add-dev-reg-repo")
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "add-dev-reg"')
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = "add-dev-reg",
		version = "0.1.0",
		dependencies = {}
	}))

	local treeDir = path.join(tmpBase, "add-dev-reg-tree")
	fs.rmdir(treeDir)
	fs.mkdir(treeDir)
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", "add-dev-reg.json"), json.encode({
		name = "add-dev-reg",
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["1.0.0"] = "1111111", ["2.0.0"] = "2222222" }
	}))

	local dir = makeProject("add-dev-reg-test")
	local ok, out = ldecli({ "--tree", treeDir, "add", "--dev", "add-dev-reg" }, dir)
	test.truthy(ok, "lde add --dev failed: " .. tostring(out)) ---@cast out -nil

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.devDependencies, "devDependencies should exist")
	local dep = config.devDependencies["add-dev-reg"]
	test.truthy(dep, "add-dev-reg should be in devDependencies")
	test.equal(dep.version, "^2.0.0", "a bare add floats from the newest version")
	test.falsy(config.dependencies?.["add-dev-reg"], "add-dev-reg should not be in dependencies")
	test.includes(out, "+ add-dev-reg ^2.0.0  dev")
end)

test.it("lde add removes the dep entry from lde.lock if present", function()
	local dir = makeProject("add-lockfile-test")
	fs.write(path.join(dir, "lde.lock"), json.encode({
		version = "1",
		dependencies = {
			mypkg = { path = "../mypkg" }
		}
	}))
	fs.mkdir(path.join(dir, "target"))
	fs.write(path.join(dir, "target", ".installed"), "stale")

	ldecli({ "add", "mypkg", "--path", "../mypkg" }, dir)

	local lockRaw = fs.read(path.join(dir, "lde.lock"))
	test.truthy(lockRaw, "lde.lock should still exist") ---@cast lockRaw -nil
	local lock = json.decode(lockRaw) ---@cast lock table<string, any>
	test.falsy(lock.dependencies["mypkg"], "stale lockfile entry should be removed after lde add")
	test.falsy(fs.exists(path.join(dir, "target", ".installed")), ".installed should be deleted")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add --git pins the commit in the lockfile at add time", function()
	-- Local repo so the whole flow is offline (lsRemote + clone on local paths).
	-- The package inside the repo must be named "addgit" — that's the require
	-- alias findNamedPackage matches against during sync.
	local repoDir = makeGitRepo("add-git-repo", "addgit")

	local dir = makeProject("add-git-test")
	local ok, out = ldecli({ "add", "addgit", "--git", repoDir }, dir)
	test.truthy(ok, "lde add --git failed: " .. tostring(out))

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.truthy(config.dependencies["addgit"], "addgit should be in dependencies")
	test.equal(config.dependencies["addgit"].git, repoDir)

	-- The commit is auto-pinned by add itself (lsRemote at add time): the
	-- lockfile is created immediately and carries the resolved HEAD sha.
	const lockPath = path.join(dir, "lde.lock")
	test.truthy(fs.exists(lockPath), "lde add --git must create the lockfile")
	local lockRaw = fs.read(lockPath) ---@cast lockRaw -nil
	local lock = json.decode(lockRaw) ---@cast lock table<string, any>
	local entry = lock.dependencies["addgit"]
	test.truthy(entry?.commit, "add must pin the commit immediately")
	test.truthy(entry.commit:match("^%x+$"), "expected a hex commit sha")
	test.equal(entry.git, repoDir)

	-- sync reuses the add-time pin (no re-resolution) and installs the dep.
	local ok2, out2 = ldecli({ "sync" }, dir)
	test.truthy(ok2, "sync failed: " .. tostring(out2))
	const lockAfterRaw = fs.read(lockPath) ---@cast lockAfterRaw -nil
	const lockAfter = json.decode(lockAfterRaw) ---@cast lockAfter table<string, any>
	test.equal(lockAfter.dependencies["addgit"].commit, entry.commit, "sync must keep the add-time pin")
	test.truthy(fs.exists(path.join(dir, "target", "addgit", "init.lua")))
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add --git fails on a nonexistent repository and leaves the manifest untouched", function()
	local dir = makeProject("add-git-missing-test")
	local ok, out = ldecli({ "add", "missing", "--git", path.join(tmpBase, "no-such-repo") }, dir)
	test.falsy(ok, "adding a nonexistent repo must fail")
	test.includes(out or "", "Failed to resolve")

	-- The failed add must not have written the manifest or a lockfile.
	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.falsy(config.dependencies["missing"], "manifest must be untouched after a failed add")
	test.falsy(fs.exists(path.join(dir, "lde.lock")), "no lockfile should be written on a failed add")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add --git --commit skips resolution and records the pin offline", function()
	local dir = makeProject("add-git-commit-test")
	-- A commit that need not exist: --commit is a deliberate pin, so add must
	-- not reach the network. The manifest carries it verbatim.
	local ok, out = ldecli({ "add", "pinned", "--git", "https://example.com/pinned.git", "--commit", "deadbeef" }, dir)
	test.truthy(ok, "lde add --git --commit failed: " .. tostring(out))

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	local dep = config.dependencies["pinned"]
	test.truthy(dep, "pinned should be in dependencies")
	test.equal(dep.git, "https://example.com/pinned.git")
	test.equal(dep.commit, "deadbeef")

	local lockRaw = fs.read(path.join(dir, "lde.lock")) ---@cast lockRaw -nil
	local lock = json.decode(lockRaw) ---@cast lock table<string, any>
	test.equal(lock.dependencies["pinned"].commit, "deadbeef", "lockfile should carry the explicit commit")
end)

test.it("lde add <name>@latest pins the newest version", function()
	-- Fully offline fake registry (see the --dev registry test above).
	local repoDir = path.join(tmpBase, "add-latest-repo")
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "add-latest"')
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = "add-latest",
		version = "0.1.0",
		dependencies = {}
	}))

	local treeDir = path.join(tmpBase, "add-latest-reg")
	fs.rmdir(treeDir)
	fs.mkdir(treeDir)
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", "add-latest.json"), json.encode({
		name = "add-latest",
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["1.0.0"] = "1111111", ["2.0.0"] = "2222222" }
	}))

	local dir = makeProject("add-latest-test")
	local ok, out = ldecli({ "--tree", treeDir, "add", "add-latest@latest" }, dir)
	test.truthy(ok, "lde add add-latest@latest failed: " .. tostring(out)) ---@cast out -nil

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	local dep = config.dependencies["add-latest"]
	test.truthy(dep, "add-latest should be in dependencies")
	-- @latest resolves to the newest version at add time, saved as a caret
	-- range so the dependency keeps moving from there.
	test.equal(dep.version, "^2.0.0")
end)

--
-- Re-pinning existing dependencies (lde add name@version / --version)
--

test.it("lde add name@version re-pins an existing luarocks dep", function()
	local dir = makeProject("repin-rocks-test")
	local ok, out = ldecli({ "add", "rocks:semver" }, dir)
	test.truthy(ok, "first add failed: " .. tostring(out)) ---@cast out -nil

	-- No rocks: prefix needed: the existing entry's kind routes the update.
	ok, out = ldecli({ "add", "semver@1.1.0" }, dir)
	test.truthy(ok, "re-pin failed: " .. tostring(out))
	test.includes(out or "", "~ semver 1.1.0  luarocks")

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.equal(config.dependencies.semver.version, "1.1.0")

	-- The --version flag form re-pins the same way.
	ok, out = ldecli({ "add", "semver", "--version", "1.2.0" }, dir)
	test.truthy(ok, "--version re-pin failed: " .. tostring(out))
	test.includes(out or "", "~ ")

	raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	config = json.decode(raw) ---@cast config table<string, any>
	test.equal(config.dependencies.semver.version, "1.2.0")
end)

test.it("lde add with no version on an existing dep still warns", function()
	local dir = makeProject("repin-warn-test")
	local ok, out = ldecli({ "add", "rocks:semver" }, dir)
	test.truthy(ok, "first add failed: " .. tostring(out)) ---@cast out -nil

	ok, out = ldecli({ "add", "semver" }, dir)
	test.truthy(ok)
	test.includes(out or "", "is a dependency already")

	-- The manifest is untouched: no version pin appears.
	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.falsy(config.dependencies.semver.version, "bare add must not pin a version")
end)

test.it("lde add an existing dep to a nonexistent version fails cleanly", function()
	local dir = makeProject("repin-badver-test")
	local ok, out = ldecli({ "add", "rocks:semver" }, dir)
	test.truthy(ok, "first add failed: " .. tostring(out)) ---@cast out -nil

	ok, out = ldecli({ "add", "semver@99.0.0" }, dir)
	test.falsy(ok, "nonexistent version must fail")
	test.includes(out or "", "No version of")
end)

test.skipIf(env.var("ANDROID_ROOT") ~= nil)("lde add version on a git/path dep fails cleanly", function()
	local dir = makeProject("repin-git-test")
	local repoDir = makeGitRepo("repin-git-repo")
	local ok, out = ldecli({ "add", "mypkg", "--git", repoDir }, dir)
	test.truthy(ok, "git add failed: " .. tostring(out))

	ok, out = ldecli({ "add", "mypkg@1.0.0" }, dir)
	test.falsy(ok, "version on a git dep must fail")
	test.includes(out or "", "git dependency")

	ok, out = ldecli({ "add", "mypkg", "--path", "../mylib" }, dir)
	test.truthy(ok, "switching to a path dep failed: " .. tostring(out))
	test.includes(out or "", "~ ")
	ok, out = ldecli({ "add", "mypkg@1.0.0" }, dir)
	test.falsy(ok, "version on a path dep must fail")
	test.includes(out or "", "path dependency")
end)

test.it("lde add name@version re-pins an existing registry dep", function()
	-- Fully offline fake registry (same shape as the @latest test above).
	local repoDir = path.join(tmpBase, "repin-reg-repo")
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "repin-reg"')
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = "repin-reg",
		version = "0.1.0",
		dependencies = {}
	}))

	local treeDir = path.join(tmpBase, "repin-reg-tree")
	fs.rmdir(treeDir)
	fs.mkdir(treeDir)
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", "repin-reg.json"), json.encode({
		name = "repin-reg",
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["1.0.0"] = "1111111", ["2.0.0"] = "2222222" }
	}))

	local dir = makeProject("repin-reg-test")
	local ok, out = ldecli({ "--tree", treeDir, "add", "repin-reg" }, dir)
	test.truthy(ok, "first add failed: " .. tostring(out)) ---@cast out -nil

	ok, out = ldecli({ "--tree", treeDir, "add", "repin-reg@1.0.0" }, dir)
	test.truthy(ok, "re-pin failed: " .. tostring(out))
	test.includes(out or "", "~ ")

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.equal(config.dependencies["repin-reg"].version, "^1.0.0")
end)

test.it("lde add keeps a written range as-is and saves an exact version as a caret", function()
	local repoDir = path.join(tmpBase, "partial-reg-repo")
	fs.rmdir(repoDir)
	fs.mkdir(repoDir)
	fs.mkdir(path.join(repoDir, "src"))
	fs.write(path.join(repoDir, "src", "init.lua"), 'return "partial-reg"')
	fs.write(path.join(repoDir, "lde.json"), json.encode({
		name = "partial-reg",
		version = "0.1.0",
		dependencies = {}
	}))

	local treeDir = path.join(tmpBase, "partial-reg-tree")
	fs.rmdir(treeDir)
	fs.mkdir(treeDir)
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.write(path.join(treeDir, "registry", "packages", "partial-reg.json"), json.encode({
		name = "partial-reg",
		description = "offline test package",
		git = repoDir,
		branch = "master",
		versions = { ["1.0.0"] = "1111111", ["1.2.0"] = "2222222", ["2.0.0"] = "3333333" }
	}))

	local dir = makeProject("partial-reg-test")
	-- "1" is the whole 1.x prefix: the newest 1.x resolves, and a range the
	-- user wrote is saved exactly as written.
	local ok, out = ldecli({ "--tree", treeDir, "add", "partial-reg@1" }, dir)
	test.truthy(ok, "partial version add failed: " .. tostring(out)) ---@cast out -nil

	local raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	local config = json.decode(raw) ---@cast config table<string, any>
	test.equal(config.dependencies["partial-reg"].version, "1")

	-- An exact version is saved as a caret range, like a bare add.
	ok, out = ldecli({ "--tree", treeDir, "add", "partial-reg@1.2.0" }, dir)
	test.truthy(ok, "exact version add failed: " .. tostring(out)) ---@cast out -nil
	raw = fs.read(path.join(dir, "lde.json")) ---@cast raw -nil
	config = json.decode(raw) ---@cast config table<string, any>
	test.equal(config.dependencies["partial-reg"].version, "^1.2.0")

	-- A version that only looks exact stays exact, range or not.
	ok, out = ldecli({ "--tree", treeDir, "add", "partial-reg@1.2.1" }, dir)
	test.falsy(ok, "a missing exact version must fail")
	test.includes(out or "", "not found")
end)

test.it("add takes several names", function()
	local treeDir = path.join(tmpBase, "several-tree")
	fs.mkdirAll(path.join(treeDir, "registry", "packages"))
	fs.mkdir(path.join(treeDir, "registry", ".git"))
	for _, name in ipairs({ "several-a", "several-b" }) do
		fs.write(path.join(treeDir, "registry", "packages", name .. ".json"), json.encode({
			name = name,
			git = path.join(tmpBase, "several-repo"),
			branch = "master",
			versions = { ["1.0.0"] = "1111111" }
		}))
	end

	local dir = makeProject("several-test")
	local ok, out = ldecli({ "--tree", treeDir, "add", "several-a", "several-b@1.0.0" }, dir)
	test.truthy(ok, tostring(out))
	local config = json.decode(assert(fs.read(path.join(dir, "lde.json")))) ---@cast config table<string, any>
	test.equal(config.dependencies["several-a"].version, "^1.0.0")
	test.equal(config.dependencies["several-b"].version, "^1.0.0")

	ok, out = ldecli({ "--tree", treeDir, "add", "one", "two", "--path", "../x" }, dir)
	test.falsy(ok, "one path cannot be for two packages")
	test.includes(out or "", "one, two")
end)

-- Unit tests for lde-core.global's offline, pure helpers: cache-dir naming,
-- git URL parsing, and git-repo planning (planGitRepo / getOrInitGitRepo with
-- pinned commits never touch the network). Network-backed paths (registry
-- sync, tarball downloads, cloneDir) are exercised elsewhere via the CLI.
const test = require("lde-test")

const lde = require("lde-core")
const global = lde.global

const fs = require("fs")
const env = require("env")
const git2 = require("git2-sys")
local path = require("path")
const json = require("json")

local tmpBase = path.join(env.tmpdir(), "lde-global-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

--
-- Cache directory naming
--

test.it("getGitRepoDir combines sanitized repo name and commit", function()
	local dir = global.getGitRepoDir("middleclass", "abc123")
	test.equal(dir, path.join(global.getGitCacheDir(), "middleclass-abc123"))
end)

test.it("getGitRepoDir sanitizes unsafe characters but keeps namespace slashes", function()
	local dir = global.getGitRepoDir("my/repo name", "x y")
	-- Space -> _, "-" separator, and the "/" nests the cache dir instead of
	-- flattening (so namespaced names can't collide with flat ones).
	test.equal(dir, path.join(global.getGitCacheDir(), "my", "repo_name-x_y"))
end)

test.it("getGitRepoDir nests namespaced names instead of flattening them", function()
	local dir = global.getGitRepoDir("ns/pkg", "abc123")
	test.equal(dir, path.join(global.getGitCacheDir(), "ns", "pkg-abc123"))
end)

test.it("getArchiveDir keys the tar cache by sanitized URL", function()
	local dir = global.getArchiveDir("https://example.com/pkg-1.0.tar.gz")
	test.truthy(dir:find(global.getTarCacheDir() .. path.separator))
	test.truthy(dir:find("pkg%-1_0_tar_gz$"))
end)

test.it("cache subdirectories live under the lde dir", function()
	local root = global.getDir()
	test.equal(global.getGitCacheDir(), path.join(root, "git"))
	test.equal(global.getTarCacheDir(), path.join(root, "tar"))
	test.equal(global.getRockspecCacheDir(), path.join(root, "rockspecs"))
	test.equal(global.getToolsDir(), path.join(root, "tools"))
end)

--
-- Git URL helpers
--

test.it("parseGitUrl extracts the branch from a /tree/ URL", function()
	local cloneUrl, branch = global.parseGitUrl("https://github.com/user/repo/tree/main")
	test.equal(cloneUrl, "https://github.com/user/repo.git")
	test.equal(branch, "main")
end)

test.it("parseGitUrl leaves plain URLs untouched", function()
	local cloneUrl, branch = global.parseGitUrl("https://github.com/user/repo")
	test.equal(cloneUrl, "https://github.com/user/repo")
	test.equal(branch, nil)

	local withGit = global.parseGitUrl("https://github.com/user/repo.git")
	test.equal(withGit, "https://github.com/user/repo.git")
end)

test.it("repoNameFromUrl strips the .git suffix", function()
	test.equal(global.repoNameFromUrl("https://github.com/user/repo.git"), "repo")
	test.equal(global.repoNameFromUrl("https://github.com/user/repo"), "repo")
	test.equal(global.repoNameFromUrl("git@github.com:user/repo.git"), "repo")
end)

--
-- planGitRepo (no downloads: plans only)
--

test.it("planGitRepo pins a tarball plan for recognized hosts", function()
	local plan = global.planGitRepo("mypkg", "https://github.com/user/repo.git", nil, "abc123")
	test.equal(plan.dir, global.getGitRepoDir("mypkg", "abc123"))
	test.equal(plan.commit, "abc123")
	test.truthy(plan.tarballUrl, "github URLs must plan a tarball download")
	test.equal(plan.archiveFile, plan.dir .. ".archive")
	test.falsy(plan.clone)
end)

test.it("planGitRepo builds tarball URLs for codeberg and bitbucket", function()
	const codeberg = global.planGitRepo("mypkg", "https://codeberg.org/user/repo.git", nil, "codeberg123")
	test.equal(codeberg.tarballUrl, "https://codeberg.org/user/repo/archive/codeberg123.tar.gz")
	test.falsy(codeberg.clone)

	const bitbucket = global.planGitRepo("mypkg", "https://bitbucket.org/user/repo", nil, "bitbucket123")
	test.equal(bitbucket.tarballUrl, "https://bitbucket.org/user/repo/get/bitbucket123.tar.gz")
	test.falsy(bitbucket.clone)
end)

test.it("planGitRepo plans a git clone for unrecognized hosts", function()
	local plan = global.planGitRepo("mypkg", "/tmp/some/repo", "dev", "abc123")
	test.truthy(plan.clone, "local/unknown hosts must plan a git clone")
	test.equal(plan.clone.repoName, "mypkg")
	test.equal(plan.clone.repoUrl, "/tmp/some/repo")
	test.equal(plan.clone.commit, "abc123")
	test.equal(plan.clone.branch, "dev")
	test.falsy(plan.tarballUrl)
end)

test.it("planGitRepo returns no content plan when the repo is already cached", function()
	local commit = "cached123"
	local repoDir = global.getGitRepoDir("cachedpkg", commit)
	fs.rmdir(repoDir)
	fs.mkdirAll(repoDir)
	-- A cached dir is one that carried a completed materialization (the
	-- completion marker written by extract/clone).
	global.markGitRepoCached(repoDir)

	local plan = global.planGitRepo("cachedpkg", "https://github.com/user/repo.git", nil, commit)
	test.equal(plan.dir, repoDir)
	test.falsy(plan.tarballUrl, "cached repos must not plan a download")
	test.falsy(plan.clone)
end)

test.it("planGitRepo adopts a legacy cached dir that still yields the package", function()
	local commit = "legacy123"
	local repoDir = global.getGitRepoDir("legacypkg", commit)
	fs.rmdir(repoDir)
	fs.mkdirAll(repoDir)
	-- A dir materialized before the completion marker existed: no marker, but
	-- a usable package. It must count as cached (and be adopted with a marker)
	-- instead of being re-downloaded.
	fs.write(path.join(repoDir, "lde.json"), json.encode({ name = "legacypkg", version = "0.1.0" }))

	local plan = global.planGitRepo("legacypkg", "https://github.com/user/repo.git", nil, commit)
	test.equal(plan.dir, repoDir)
	test.falsy(plan.tarballUrl, "adopted legacy dirs must not plan a download")
	test.truthy(fs.exists(path.join(repoDir, ".lde-complete")), "legacy dir must be adopted with a marker")
end)

test.it("planGitRepo heals a partial cache dir from an interrupted run", function()
	local commit = "partial123"
	local repoDir = global.getGitRepoDir("partialpkg", commit)
	fs.rmdir(repoDir)
	fs.mkdirAll(repoDir)
	-- A half-extracted tree (no marker, no usable package): the exact state an
	-- interrupted download/extract leaves behind. planGitRepo must wipe it and
	-- plan a fresh download, or the walk would trust it and fail with
	-- "No lde.json with name '<name>' found in: <dir>".
	fs.write(path.join(repoDir, "README.md"), "partial")

	local plan = global.planGitRepo("partialpkg", "https://github.com/user/repo.git", nil, commit)
	test.falsy(fs.exists(repoDir), "partial cache dir must be removed")
	test.truthy(plan.tarballUrl, "a fresh download must be planned")
end)

--
-- openEnclosingRepo (no network)
--

test.it("openEnclosingRepo finds the repository enclosing a nested package dir", function()
	local repoDir = path.join(tmpBase, "enclosing-repo")
	const nested = path.join(repoDir, "packages", "pkg")
	fs.mkdirAll(nested)
	const created = assert(git2.init(repoDir))
	created:free()

	const direct = assert(git2.open(repoDir))
	local expectedWorkdir = direct:workdir()
	direct:free()
	test.truthy(expectedWorkdir) ---@cast expectedWorkdir -nil

	local repo, err = global.openEnclosingRepo(nested)
	test.truthy(repo, err) ---@cast repo -nil
	local workdir = repo:workdir()
	test.truthy(workdir) ---@cast workdir -nil
	test.equal(workdir, expectedWorkdir, "must open the enclosing repo, not the nested dir")
	test.falsy(workdir:find("packages", 1, true), "the nested package dir must not be the workdir")
	repo:free()
end)

--
-- getOrInitGitRepo with a warm cache (no network)
--

test.it("getOrInitGitRepo returns the cached dir without resolving anything", function()
	local commit = "warmcached123"
	local repoDir = global.getGitRepoDir("warmpkg", commit)
	fs.rmdir(repoDir)
	fs.mkdirAll(repoDir)
	global.markGitRepoCached(repoDir)

	local dir, resolved = global.getOrInitGitRepo("warmpkg", "https://example.com/repo.git", nil, commit)
	test.equal(dir, repoDir)
	test.equal(resolved, commit, "the pinned commit must be used as-is")
end)

test.it("getOrInitGitRepo heals a partial cache dir and re-fetches", function()
	local commit = "warmpartial123"
	local repoDir = global.getGitRepoDir("warmpartial", commit)
	fs.rmdir(repoDir)
	fs.mkdirAll(repoDir)
	fs.write(path.join(repoDir, "README.md"), "partial")

	-- A local repo is an unrecognized host, so the heal path re-fetches via
	-- shallowClone; assert it happens by pointing the URL at a git repo that
	-- does not exist and checking the failure is a clone failure (not the
	-- "already cached" fast path, which would have returned the partial dir).
	local ok, err = pcall(function() global.getOrInitGitRepo("warmpartial", "/nonexistent/repo", nil, commit) end)
	test.falsy(ok, "a partial dir must not be returned as cached")
	test.falsy(fs.exists(repoDir), "partial cache dir must be removed before re-fetch")
	test.truthy(tostring(err):find("clone", 1, true) or tostring(err):find("Failed", 1, true))
end)

test.it("getOrInitGitRepo refuses a tarball which is not the published one", function()
	const curl = require("curl-sys")
	const download = curl.download
	const commit = "hashed123"
	const repoDir = global.getGitRepoDir("hashedpkg", commit)
	fs.rmdir(repoDir)

	const staging = path.join(env.tmpdir(), "lde-hashed-repo")
	fs.rmdir(staging)
	fs.mkdirAll(path.join(staging, "repo-1"))
	fs.write(path.join(staging, "repo-1", "lde.json"), '{ "name": "hashedpkg", "version": "0.1.0" }')
	const tarball = path.join(env.tmpdir(), "lde-hashed-repo.tar.gz")
	require("process").exec("tar", { "-czf", tarball, "-C", staging, "repo-1" })
	curl.download = function(_, dest) return fs.copy(tarball, dest), nil end

	const url = "https://github.com/example/hashedpkg.git"
	local ok, err = pcall(global.getOrInitGitRepo, "hashedpkg", url, nil, commit, nil, string.rep("0", 64))
	const isLeft = fs.exists(repoDir)
	const hash = require("lde-core.util.sha256").sumhexa(assert(fs.read(tarball)))
	local good, dir = pcall(global.getOrInitGitRepo, "hashedpkg", url, nil, commit, nil, hash)
	curl.download = download

	test.falsy(ok)
	test.includes(tostring(err), "SHA-256 check")
	test.falsy(isLeft, "nothing of it stays in the cache")
	test.truthy(good, tostring(dir))
	test.truthy(fs.exists(path.join(repoDir, "lde.json")))
	fs.rmdir(repoDir)
	fs.rmdir(staging)
	fs.delete(tarball)
end)

--
-- Dir resolution: --tree override vs LDE_HOME vs ~/.lde
--

const savedLdeHome = env.var("LDE_HOME")

test.afterEach(function()
	env.set("LDE_HOME", savedLdeHome)
	global.setDir(nil)
end)

test.it("getUserDir defaults to ~/.lde without LDE_HOME", function()
	env.set("LDE_HOME", nil)
	local home = assert(env.var("HOME") or env.var("USERPROFILE"), "tests need HOME or USERPROFILE set")
	test.equal(global.getUserDir(), path.join(home, ".lde"))
	test.equal(global.getDir(), path.join(home, ".lde"), "getDir must default to the user dir")
end)

test.it("LDE_HOME replaces ~/.lde for the user dir and the default tree dir", function()
	local custom = path.join(env.tmpdir(), "lde-dir-custom")
	env.set("LDE_HOME", custom)

	test.equal(global.getUserDir(), custom, "getUserDir must return LDE_HOME")
	test.equal(global.getDir(), custom, "getDir must build off getUserDir")
	test.equal(global.getGitCacheDir(), path.join(custom, "git"))
	test.equal(global.getToolsDir(), path.join(custom, "tools"))
end)

test.it("an empty LDE_HOME is ignored", function()
	env.set("LDE_HOME", "")
	local home = assert(env.var("HOME") or env.var("USERPROFILE"), "tests need HOME or USERPROFILE set")
	test.equal(global.getUserDir(), path.join(home, ".lde"))
end)

test.it("--tree wins over LDE_HOME for getDir but not getUserDir", function()
	local custom = path.join(env.tmpdir(), "lde-dir-custom")
	local tree = path.join(env.tmpdir(), "lde-dir-tree")
	env.set("LDE_HOME", custom)
	global.setDir(tree)

	test.equal(global.getDir(), tree, "--tree must override the user dir")
	test.equal(global.getUserDir(), custom, "getUserDir must ignore --tree")
	test.equal(global.getGitCacheDir(), path.join(tree, "git"), "caches must follow --tree")
end)

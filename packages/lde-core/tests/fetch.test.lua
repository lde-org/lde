const test = require("lde-test")
const freshness = require("lde-core.fetch.freshness")
const fs = require("fs")
const env = require("env")
const path = require("path")
const process = require("process")
const server = require("tests.lib.server")
const archive = require("lde-core.fetch.archive")
const cache = require("lde-core.fetch.cache")
const dirs = require("lde-core.home.dirs")
const download = require("lde-core.fetch.download")
const errors = require("lde-core.base.error")
const git = require("lde-core.fetch.git")
const gitUrl = require("lde-core.fetch.git-url")
const project = require("tests.lib.project")
const repository = require("tests.lib.repository")
const sha256 = require("util.sha256")

env.set("LDE_HOME", path.join(env.tmpdir(), "home"))
const URL = "https://x/pkg-1.0.tar.gz"

---@param files table<string, string>
---@return string content # Of a .tar.gz
local function pack(files)
	const dir = project.write("packed", files)
	const file = path.join(env.tmpdir(), "packed.tar.gz")
	test.equal(process.exec("tar", { "-czf", file, "-C", dir, "." }), 0)
	fs.rmdir(dir)
	return assert(fs.read(file))
end

---@param run fun()
---@return string
local function errorOf(run)
	const isDone, err = pcall(run)
	test.falsy(isDone, "it must fail")
	return errors.message(err)
end

test.it("lde's directory follows LDE_HOME, and --tree only changes what belongs to it", function()
	const home = path.join(env.tmpdir(), "home")
	test.equal(dirs.getUserDir(), home)
	test.equal(dirs.getDir(), home)
	dirs.setDir(path.join(env.tmpdir(), "tree"))
	test.equal(dirs.getUserDir(), home)
	test.equal(dirs.getGitCacheDir(), path.join(env.tmpdir(), "tree", "git"))
	dirs.setDir(home)
end)

test.it("downloads an archive once, and only the one that was published", function()
	const content = pack({ ["pkg-1.0/init.lua"] = "return 1" })
	server.files[URL] = content
	const hash = sha256.sumhexa(content)
	const dir, sourceDir = archive.getOrInitArchive(URL, false, nil, hash)
	test.equal(sourceDir, path.join(dir, "pkg-1.0"))
	test.equal(fs.read(path.join(sourceDir, "init.lua")), "return 1")
	const count = #server.requests
	archive.getOrInitArchive(URL, true, nil, hash:upper())
	test.equal(#server.requests, count)

	const other = "https://x/other.tar.gz"
	server.files[other] = content
	test.includes(errorOf(|| -> archive.getOrInitArchive(other, false, nil, ("0"):rep(64))), "SHA-256 check")
	test.includes(errorOf(|| -> archive.getOrInitArchive(other, false, { url = other, md5 = ("0"):rep(32) })), "MD5 check")
	test.falsy(fs.exists(archive.getArchiveDir(other)))
	test.includes(errorOf(|| -> archive.getOrInitArchive("https://x/never", true)), "offline")
	test.includes(errorOf(|| -> archive.getOrInitArchive("https://x/never")), "404")
end)

test.it("refuses what is no archive, or writes outside of its directory", function()
	server.files["https://x/page"] = "<html>not found</html>"
	test.includes(errorOf(|| -> archive.getOrInitArchive("https://x/page")), "not an archive")
	if jit.os == "Windows" then return end
	const dir = project.write("evil", { ["a"] = "x", ["inner/b"] = "" })
	const file = path.join(env.tmpdir(), "evil.tar.gz")
	test.equal(process.exec("tar", { "-czPf", file, "../a" }, { cwd = path.join(dir, "inner") }), 0)
	server.files["https://x/evil"] = assert(fs.read(file))
	test.includes(errorOf(|| -> archive.getOrInitArchive("https://x/evil")), "outside of its directory")
end)

test.it("finds the source in an archive like LuaRocks does", function()
	const cases = { ---@type { files: string[], dir: string?, file: string?, expected: string }[]
		{ files = { "pkg/init.lua" }, expected = "pkg" }, { files = { "a/x.lua", "b/y.lua" }, expected = "." },
		{ files = { "mod.lua" }, expected = "." }, { files = { "a/x.lua", "b/y.lua" }, dir = "b", expected = "b" },
		{ files = { "a/x.lua" }, dir = "gone", expected = "a" }, { files = { "lde.json", "src/init.lua" }, expected = "." },
		{ files = { "one.lua", "doc/x" }, file = "one.lua", expected = "." },
	}
	for index, case in ipairs(cases) do
		const files = {} ---@type table<string, string>
		for _, name in ipairs(case.files) do files[name] = "" end
		const dir = project.write("layout" .. index, files)
		test.equal(archive.sourceDirFor(dir, case.dir, case.file), path.normalize(path.join(dir, case.expected)), "case " .. index)
	end
end)

test.it("waits for a server which has a bad moment, and the other files do not", function()
	const batch, order = download.batch(), {} ---@type lde.fetch.Batch, string[]
	for _, name in ipairs({ "busy", "ready" }) do
		server.files["https://x/" .. name] = name
		batch:add("https://x/" .. name, path.join(env.tmpdir(), "patient", name), |err| -> table.insert(order, name .. " " .. tostring(err)))
	end
	server.failures["https://x/busy"] = 2
	const startedAt = os.time()
	batch:run(function() end)
	batch:close()
	test.deepEqual(order, { "ready nil", "busy nil" })
	test.truthy(os.time() - startedAt >= 1, "it waited")
end)

test.it("downloads many files at the same time, a common one only once, and tries again", function()
	const batch, results = download.batch(), {} ---@type lde.fetch.Batch, string[]
	---@param name string
	---@return string
	local function place(name) return path.join(env.tmpdir(), "batch", name) end
	server.files["https://x/a"], server.files["https://x/b"] = "a", "b"
	server.requests = {}
	batch:add("https://x/a", place("a"), function(err)
		results[#results + 1] = "a " .. tostring(err)
		-- What is found out from one file can lead to another.
		batch:add("https://x/b", place("b"), function(second) results[#results + 1] = "b " .. tostring(second) end)
	end)
	batch:add("https://x/a", place("a"), function() results[#results + 1] = "a again" end)
	batch:add("https://x/gone", place("gone"), function(err) results[#results + 1] = "gone " .. tostring(err) end)
	batch:run(function() end)
	batch:close()
	table.sort(results)
	test.deepEqual(results, { "a again", "a nil", "b nil", "gone HTTP 404" })
	test.equal(#server.requests, 4, "the missing one was asked for twice")
	test.equal(fs.read(place("b")), "b")
	test.falsy(fs.exists(place("gone")))
end)

test.it("a cache directory is only used when all of it was written", function()
	const dir = project.write("cached", { ["partial"] = "" })
	test.falsy(cache.isComplete(dir))
	test.falsy(cache.create(dir, function() return nil, "interrupted" end))
	test.truthy(cache.create(dir, function(staged) return fs.write(path.join(staged, "all"), "x") end))
	test.truthy(cache.isComplete(dir) and fs.exists(path.join(dir, "all")))
	test.falsy(fs.exists(path.join(dir, "partial")))

	-- Older versions made clones which may have the wrong files.
	const clone = project.write("old-clone", { [".git/HEAD"] = "", [".lde-complete"] = "" })
	test.falsy(cache.isComplete(clone))
	-- And some have nothing else in them.
	const empty = project.write("old-empty", { [".lde-complete"] = "" })
	test.falsy(cache.isComplete(empty))
	test.falsy(cache.create(empty, || -> true), "nothing was written")
	test.truthy(cache.create(empty, |staged| -> fs.write(path.join(staged, "all"), "x")))
	test.truthy(cache.isComplete(empty))
end)

test.it("knows the addresses of repositories", function()
	test.equal(gitUrl.tarballUrl("https://github.com/u/r.git", "abc"), "https://github.com/u/r/archive/abc.tar.gz")
	test.equal(gitUrl.tarballUrl("https://codeberg.org/u/r", "abc"), "https://codeberg.org/u/r/archive/abc.tar.gz")
	test.truthy(gitUrl.tarballUrl("https://gitlab.com/u/r", "abc"))
	test.truthy(gitUrl.tarballUrl("https://bitbucket.org/u/r", "abc"))
	test.equal(gitUrl.tarballUrl("https://example.com/u/r", "abc"), nil)
	test.equal(gitUrl.normalizeGitUrl("git+https://x/r"), "https://x/r.git")
	test.deepEqual({ gitUrl.parseGitUrl("https://github.com/u/r/tree/main") }, { "https://github.com/u/r.git", "main" })
	for _, url in ipairs({ "https://x/u/r.git", "https://x/u/r", "git@x:u/r.git" }) do test.equal(gitUrl.repoNameFromUrl(url), "r") end
end)

test.it("a pinned commit is what is there, also if it is not the newest", function()
	const dir = project.write("history", { ["file.lua"] = "return 1" })
	const first = repository(dir)
	fs.write(path.join(dir, "file.lua"), "return 2")
	const second = repository(dir)
	const old = git.getOrInitGitRepo("history", dir, nil, first)
	const new, commit = git.getOrInitGitRepo("history", dir)
	test.equal(commit, second)
	test.equal(fs.read(path.join(old, "file.lua")), "return 1")
	test.equal(fs.read(path.join(new, "file.lua")), "return 2")
	test.includes(errorOf(|| -> git.getOrInitGitRepo("history", dir, "no-branch")), "no-branch")
	test.includes(errorOf(|| -> git.getOrInitGitRepo("history", dir, nil, ("0"):rep(40), true)), "offline")
	-- Names of packages may have a namespace, and must not leave the cache.
	test.includes(git.getGitRepoDir("org/pkg", "c"), path.join("git", "org", "pkg-c"))
	test.falsy(git.getGitRepoDir("../../pkg", "c"):find("..", 1, true))
end)

test.it("the archive of a commit gets the submodules which are missing there", function()
	const modules = require("lde-core.fetch.git-repository")
	const inner = project.write("module-inner", { ["inner.h"] = "inner" })
	repository(inner)
	const outer = project.write("module-outer", { ["outer.h"] = "outer" })
	repository(outer)
	test.equal(process.exec("git", { "-c", "protocol.file.allow=always", "submodule", "add", inner, "deps/inner" }, { cwd = outer }), 0)
	const commit = repository(outer)
	const dir = project.write("module-archive", { ["outer.h"] = "outer", [".gitmodules"] = assert(fs.read(path.join(outer, ".gitmodules"))) })
	test.equal(modules.addSubmodules(outer, dir, commit), nil)
	test.equal(fs.read(path.join(dir, "deps", "inner", "inner.h")), "inner")
	test.falsy(fs.exists(path.join(dir, ".git-submodules")))
end)

test.skipUnless(process.exec("bzip2", { "--version" }) == 0)("unpacks a tar.bz2", function()
	const unpack = require("lde-core.fetch.unpack")
	const dir = project.write("bzipped", { ["pkg/a.lua"] = "a" })
	const file = path.join(dir, "x.tar.bz2")
	test.equal(process.exec("tar", { "-cjf", file, "-C", dir, "pkg" }), 0)
	const into = path.join(dir, "into")
	test.truthy(unpack(assert(fs.read(file)), into, true))
	test.equal(fs.read(path.join(into, "a.lua")), "a")
end)

test.it("a repository of a known host comes as an archive, which is verified", function()
	const url = "https://github.com/u/hosted"
	server.files[assert(gitUrl.tarballUrl(url, "abc"))] = pack({ ["hosted-abc/init.lua"] = "return 'hosted'" })
	test.includes(errorOf(|| -> git.getOrInitGitRepo("hosted", url, nil, "abc", false, ("0"):rep(64))), "SHA-256")
	const dir = git.getOrInitGitRepo("hosted", url, nil, "abc")
	test.equal(fs.read(path.join(dir, "init.lua")), "return 'hosted'")
	test.includes(errorOf(|| -> git.getOrInitGitRepo("elsewhere", "https://example.com/r", nil, "abc", false, "00")), "Cannot verify")
end)

test.it("LuaRocks: finds versions, and remembers them for work without a network", function()
	project.write("home", { ["luarocks-manifest.raw"] = [[
repository = {
  gamma = {
    ["1.0-1"] = { { arch = "rockspec" }, { arch = "src" } },
    ["2.0-1"] = { { arch = "rockspec" } }
  },
  ["del-ta"] = {
    ["0.1-1"] = { { arch = "src" } }
  }
}
]] })
	const rocks = require("lde-core.fetch.rocks")
	test.deepEqual(rocks.getManifestNames(), { "gamma", "del-ta" })
	test.equal((rocks.resolveBest("gamma", "< 2.0")), "1.0-1")
	test.equal(rocks.resolveSource("gamma"), "https://luarocks.org/gamma-2.0-1.rockspec")
	test.equal(rocks.resolveSource("gamma", nil, true), "https://luarocks.org/gamma-2.0-1.rockspec")
	test.equal(rocks.resolveSource("del-ta", nil, true), nil)
	test.equal(rocks.resolveBest("missing"), nil)
	test.equal(rocks.resolveBest("gamma", ">= 3"), nil)
end)

test.it("asks a server for a file again only if there is another one", function()
	const release, url = path.join(env.tmpdir(), "release.json"), "https://x/tool"
	server.files[url], server.fingerprints[url] = "tool", "one"
	test.truthy(freshness.isOutdated(release, url, 60), "nothing is known about it")
	freshness.remember(release, "one")
	server.fingerprints[url] = "two"
	test.falsy(freshness.isOutdated(release, url, 60), "it was compared a moment ago")
	test.truthy(freshness.isOutdated(release, url, 0))
	server.fingerprints[url] = nil
	test.falsy(freshness.isOutdated(release, url, 0), "no network")
	server.fingerprints[url] = "one"
	test.falsy(freshness.isOutdated(release, url, 0))
end)

test.it("downloads a file again only if it is another one, with one request", function()
	const release, url = path.join(env.tmpdir(), "newer.json"), "https://x/list"
	server.files[url], server.fingerprints[url] = "first", '"one"'
	const first = assert(freshness.getNewer(release, url, 60, false))
	test.equal(first.body, "first")
	freshness.remember(release, freshness.fingerprintOf(first))
	const count = #server.requests
	test.equal(freshness.getNewer(release, url, 60, true), nil)
	test.equal(#server.requests, count, "it was compared a moment ago")
	test.equal(freshness.getNewer(release, url, 0, true), nil)
	test.equal(#server.requests, count + 1)
	server.files[url], server.fingerprints[url] = "second", '"two"'
	test.equal(freshness.getNewer(release, url, 0, true)?.body, "second")
end)

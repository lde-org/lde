local test = require("lde-test")
const lde = require("tests.lib.legacy")
const archiveCache = require("lde-core.fetch.archive")
const fs = require("fs")
local path = require("path")
const env = require("env")
const md5 = require("util.md5")

local tmpBase = path.join(env.tmpdir(), "lde-rockstest-tests")
fs.rmdir(tmpBase)
fs.mkdirAll(tmpBase)

---@param dir string
---@param files table<string, string>
local function writeTree(dir, files)
	for rel, content in pairs(files) do
		const abs = path.join(dir, rel)
		fs.mkdirAll(path.dirname(abs))
		fs.write(abs, content)
	end
end

--- A rockspec-backed package that runs its own test section.
---@param name string
---@param rockspec string
---@param files table<string, string>?
---@return lde.Package
local function openFixture(name, rockspec, files)
	local dir = path.join(tmpBase, name)
	fs.rmdir(dir)
	fs.mkdirAll(dir)
	writeTree(dir, files or {})
	fs.write(path.join(dir, name .. "-1.0-1.rockspec"), rockspec)
	local pkg = assert(lde.Package.openRockspec(dir))
	return pkg
end

--- Marks a fixture dir as extracted by the current layout ("2"), which is what a
--- fresh extraction writes; a marker-less dir counts as the legacy (stripped) layout.
---@param dir string
local function stampLayout(dir)
	fs.write(path.join(dir, ".lde-complete"), "2")
end

test.it("sourceDirFor prefers the declared source.dir", function()
	local root = path.join(tmpBase, "srcdir-declared")
	writeTree(root, { ["nested-1.0/init.lua"] = "return true", ["other/x.lua"] = "return true" })
	stampLayout(root)
	test.equal(archiveCache.sourceDirFor(root, "nested-1.0"), path.join(root, "nested-1.0"))
end)

test.it("a legacy cache keeps the extraction root as the source dir", function()
	-- Dirs written before the layout was tracked were stripped during extraction,
	-- so the root already is the source tree; the declared dir no longer exists.
	local root = path.join(tmpBase, "srcdir-legacy")
	writeTree(root, { ["init.lua"] = "return true", ["other/x.lua"] = "return true" })
	test.equal(archiveCache.sourceDirFor(root, "nested-1.0"), root)
end)

test.it("sourceDirFor falls back to the single top-level directory", function()
	local root = path.join(tmpBase, "srcdir-single")
	writeTree(root, { ["pkg-1.0/init.lua"] = "return true" })
	test.equal(archiveCache.sourceDirFor(root), path.join(root, "pkg-1.0"))
end)

test.it("sourceDirFor keeps the root for multi-root and wrapper-less archives", function()
	local multi = path.join(tmpBase, "srcdir-multi")
	writeTree(multi, { ["a/x.lua"] = "", ["b/y.lua"] = "" })
	test.equal(archiveCache.sourceDirFor(multi), multi, "a multi-root archive must not be merged")

	local flat = path.join(tmpBase, "srcdir-flat")
	writeTree(flat, { ["mod.lua"] = "return true" })
	test.equal(archiveCache.sourceDirFor(flat), flat, "a wrapper-less archive extracts at the root")
end)

test.it("a declared source.dir that is missing falls back to the extraction root", function()
	local root = path.join(tmpBase, "srcdir-missing")
	writeTree(root, { ["pkg-1.0/init.lua"] = "return true" })
	test.equal(archiveCache.sourceDirFor(root, "nope-2.0"), root)
end)

test.it("source.md5 is verified on download and a mismatch is rejected", function()
	-- An immutable tagged tarball, so the digest below stays valid. The check runs
	-- on fresh downloads, so each case clears the cache entry first.
	const url = "https://github.com/kikito/middleclass/archive/v4.1.1.tar.gz"
	const cacheDir = archiveCache.getArchiveDir(url)

	fs.rmdir(cacheDir)
	local ok, err = pcall(archiveCache.getOrInitArchive, url, false, { md5 = "00000000000000000000000000000000" })
	test.falsy(ok, "a wrong md5 must fail the download")
	test.includes(tostring(err), "MD5 check for")

	fs.rmdir(cacheDir)
	local ok2, dir = pcall(archiveCache.getOrInitArchive, url, false,
		{ md5 = "94b4551032465cc80b888871c690a6c3" })
	test.truthy(ok2, "the matching md5 must be accepted: " .. tostring(dir))
	test.truthy(fs.isfile(path.join(cacheDir, "middleclass-4.1.1", "middleclass.lua")),
		"the verified archive is extracted")
end)


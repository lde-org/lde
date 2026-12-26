-- Unit tests for lde-core.util's luarocks URL cache and its offline src-rock
-- fallback. Both are hermetic: HOME is redirected to a throwaway dir so the
-- real ~/.lde url cache and manifest are never read or written.
const test = require("lde-test")

const fs = require("fs")
const env = require("env")
const path = require("path")
const json = require("json")
const process = require("process")

local tmpBase = path.join(env.tmpdir(), "lde-util-tests")
fs.rmdir(tmpBase)
fs.mkdirAll(tmpBase)

const realHome = env.var("HOME") or env.var("USERPROFILE")
test.truthy(env.set("HOME", tmpBase), "could not redirect HOME for test isolation")
test.afterAll(function()
	env.set("HOME", realHome)
end)

const rocksClient = require("lde-core.fetch.rocks")
const rocks = require("lde-core.install.rocks")
const lde = require("tests.lib.legacy")

local userDir = path.join(tmpBase, ".lde")
fs.mkdirAll(userDir)

--
-- The URL cache must survive a manifest refresh
--

test.it("URL cache entries survive a manifest refresh and a later resolution", function()
	-- Pre-existing entries (e.g. cerulean, busted) written before the manifest
	-- was last refreshed — the condition that used to drop the whole persisted
	-- cache on the next online resolution.
	local cachePath = path.join(userDir, "luarocks-url-cache-5.1.json")
	fs.write(cachePath, json.encode({
		alpha = { url = "https://luarocks.org/alpha-1.0.0-1.src.rock", arch = "src" },
		beta  = { url = "https://luarocks.org/beta-2.0.0-1.src.rock", arch = "src" },
	}))
	const touchCode = process.exec("touch", { "-t", "202001010000", cachePath })
	test.truthy(touchCode == 0, "touch url cache to an old mtime failed: " .. tostring(touchCode))

	-- A freshly refreshed manifest (mtime = now), the state `lde search` or
	-- `lde outdated` leaves behind.
	fs.write(path.join(userDir, "luarocks-manifest.raw"),
		'repository = {\n  gamma = {\n    ["1.0.0-1"] = {\n      arch = "src"\n    }\n  }\n}\n')

	local url, arch, err = rocksClient.resolveSource("gamma", nil, false)
	test.truthy(url, "unversioned online resolution failed: " .. tostring(err))
	test.equal(arch, "src")
	test.includes(url or "", "gamma-1.0.0-1.src.rock")

	-- The persisted cache must still contain the pre-existing entries plus the
	-- newly resolved one. The regression this guards against rewrote the file
	-- with only the package being resolved right now, breaking every other
	-- cached rocks tool on the next offline run.
	const persisted = json.decode(assert(fs.read(cachePath))) ---@cast persisted table<string, any>
	test.truthy(persisted.alpha, "stale url cache entries must survive a manifest refresh")
	test.truthy(persisted.beta, "stale url cache entries must survive a manifest refresh")
	test.truthy(persisted.gamma, "newly resolved entry must be persisted")
end)

--
-- The offline fallback: a materialized src rock rescues a lost URL cache entry
--

test.it("offline resolution falls back to a materialized src rock when the URL cache misses", function()
	-- A src rock that was installed earlier and is still materialized in the
	-- tar cache (dirs are named by the sanitized download URL).
	local srcRockDir = path.join(userDir, "tar", "https___fake_org_zqcachetool-1_0_0-1_src_rock")
	fs.mkdirAll(path.join(srcRockDir, "zqcachetool-1.0.0", "src"))
	fs.write(path.join(srcRockDir, "zqcachetool-1.0.0", "src", "init.lua"), 'print("hi")')
	fs.write(path.join(srcRockDir, "zqcachetool-1.0.0-1.rockspec"), [[
package = "zqcachetool"
version = "1.0.0-1"
source = { url = "https://fake.org/zqcachetool-1.0.0.tar.gz" }
build = { type = "builtin", modules = { zqcachetool = "src/init.lua" } }
]])

	-- zqcachetool is not in the url cache (alpha/beta/gamma only), so the
	-- offline lookup must recover it from the tar cache instead of erroring.
	local pkg, lockEntry, err = rocks.open("zqcachetool", nil, true)
	test.truthy(pkg, "offline open of a materialized src rock failed: " .. tostring(err)) ---@cast pkg -nil
	test.equal(pkg:getName(), "zqcachetool")
	test.truthy(lockEntry, "offline fallback must return a lock entry")
end)

--
-- The manifest package-name index (search fast path)
--

test.it("getManifestNames extracts quoted and bare keys and caches them", function()
	fs.write(path.join(userDir, "luarocks-manifest.raw"), [[
repository = {
  ["alpha-pkg"] = {
    ["1.0.0-1"] = { arch = "src" }
  },
  beta = {
    ["2.0.0-1"] = { arch = "rockspec" }
  }
}
]])

	local names = assert(rocksClient.getManifestNames())
	test.equal(#names, 2)
	const firstName, secondName = assert(names[1]), assert(names[2])
	test.includes(firstName .. "," .. secondName, "alpha-pkg")
	test.includes(firstName .. "," .. secondName, "beta")

	-- The derived index is persisted and served on the next call.
	local cachePath = path.join(userDir, "luarocks-names-5.1.json")
	test.truthy(fs.exists(cachePath), "the name index must be written")
	local cached = rocksClient.getManifestNames()
	test.equal(#cached, 2)

	-- A newer manifest rebuilds the index.
	fs.write(path.join(userDir, "luarocks-manifest.raw"), "repository = {\n  gamma = {\n    [\"3.0.0-1\"] = { arch = \"src\" }\n  }\n}\n")
	local rebuilt = rocksClient.getManifestNames()
	test.equal(#rebuilt, 1)
	test.equal(rebuilt[1], "gamma")
end)

--
-- The build lock must not resurrect a retired cache entry
--

test.it("acquiring a build lock for a retired cache entry does not recreate it", function()
	-- The compiler retry acquires the in-place build lock before retiring a
	-- broken archive. If the lock created its parent chain, a concurrent retire
	-- left an empty directory that resolution then trusted as a valid cache
	-- entry ("No rockspec found in src rock", intermittently, on every retry).
	const lock = require("dirlock")
	fs.mkdirAll(path.join(userDir, "tar"))
	local archiveDir = path.join(userDir, "tar", "retired-entry")

	const handle = lock.acquire(path.join(archiveDir, "pkg", "target", "pkg"), { isParentNeeded = true })
	test.equal(handle, nil, "there is nothing to lock when the entry is gone")
	test.falsy(fs.exists(archiveDir), "lock acquisition must not recreate the retired cache entry")
end)

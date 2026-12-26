const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const process = require("process")
const sea = require("sea")
const server = require("tests.lib.server")
const errors = require("lde-core.base.error")
const install = require("lde-core.install")
const json = require("lde-core.base.json")
const packages = require("lde-core.package")
const project = require("tests.lib.project")
const repository = require("tests.lib.repository")
const target = require("lde-core.base.target")
const update = require("lde-core.install.update")

env.set("LDE_HOME", path.join(env.tmpdir(), "home"))

---@param dir string
---@param name string
---@return boolean
local function hasInstalled(dir, name) return fs.exists(path.join(dir, "target", name)) end

---@param dir string
---@return table<string, lde.Dependency>
local function readLock(dir)
	return assert(json.read(path.join(dir, "lde.lock"))).dependencies --[[@as table<string, lde.Dependency>]]
end

---@param run fun()
---@return string
local function errorOf(run)
	const isDone, err = pcall(run)
	test.falsy(isDone, "it must fail")
	return errors.message(err)
end

---@param dir string
---@param config table<string, unknown>
---@return lde.Package
local function rewrite(dir, config)
	const manifest = { name = path.basename(dir), version = "0.1.0" } ---@type table<string, unknown>
	for key, value in pairs(config) do manifest[key] = value end
	fs.write(path.join(dir, "lde.json"), json.encode(manifest))
	return assert(packages.open(dir))
end

test.it("installs indirect dependencies, once, and again when something is missing or new", function()
	project.create("deep", {}, { ["build.lua"] = "require('lde-build'):write('built.txt', 'x')" })
	project.create("middle", { dependencies = { deep = { path = "../deep" } } })
	const package, dir = project.create("root", { dependencies = { middle = { path = "../middle" } } })
	test.match(install.dependencies(package), { count = 2, hasChanged = true, isCached = false })
	test.match(install.dependencies(package), { hasChanged = false, isCached = true })
	test.deepEqual(readLock(dir), { middle = { path = "../middle" }, deep = { path = "../deep" } })

	fs.delete(path.join(dir, "target", "middle"))
	test.truthy(install.dependencies(package).hasChanged)
	test.truthy(hasInstalled(dir, "middle"))

	fs.write(path.join(env.tmpdir(), "deep", "src", "init.lua"), "return 'new'")
	project.create("direct")
	project.create("middle", { dependencies = { deep = { path = "../deep" }, direct = { path = "../direct" } } })
	install.dependencies(package)
	test.equal(fs.read(path.join(dir, "target", "deep", "init.lua")), "return 'new'")
	test.truthy(hasInstalled(dir, "direct"), "a dependency needs something new")

	project.create("direct", {}, { ["build.lua"] = "" })
	fs.write(path.join(env.tmpdir(), "direct", "build.lua"), "require('lde-build'):write('made', '')")
	const own = rewrite(dir, { dependencies = { direct = { path = "../direct" } } })
	install.dependencies(own)
	test.falsy(hasInstalled(dir, "middle") or hasInstalled(dir, "deep"), "what is not needed any more is gone")
	fs.write(path.join(env.tmpdir(), "direct", "src", "init.lua"), "return 'newer'")
	install.dependencies(own)
	test.equal(fs.read(path.join(dir, "target", "direct", "init.lua")), "return 'newer'")
end)

test.it("dev dependencies are added, and stay in the lockfile", function()
	project.create("used")
	project.create("tool")
	const package, dir = project.create("developed", {
		dependencies = { used = { path = "../used" } }, devDependencies = { tool = { path = "../tool" } },
	})
	install.dependencies(package)
	test.falsy(hasInstalled(dir, "tool"))
	install.devDependencies(package)
	test.truthy(hasInstalled(dir, "tool") and hasInstalled(dir, "used"))
	test.truthy(install.dependencies(package).isCached)
	test.truthy(readLock(dir).tool and readLock(dir).used)
end)

test.it("packages may depend on each other, and need the same one from the same place", function()
	project.create("one", { dependencies = { two = { path = "../two" } } })
	project.create("two", { dependencies = { one = { path = "../one" } } })
	const package = project.create("circle", { dependencies = { one = { path = "../one" } } })
	test.equal(install.dependencies(package).count, 2)

	project.write("elsewhere", { ["two/lde.json"] = { name = "two", version = "0.1.0" }, ["two/src/init.lua"] = "" })
	const other = project.create("conflict", { dependencies = { one = { path = "../one" }, two = { path = "../elsewhere/two" } } })
	test.includes(errorOf(|| -> install.dependencies(other)), "Conflicting sources for dependency 'two'")
	for _, alias in ipairs({ "../out", "/abs", ".hidden" }) do
		const evil = project.create("evil", { dependencies = { [alias] = { path = "../one" } } })
		test.includes(errorOf(|| -> install.dependencies(evil)), "Invalid name")
	end
end)

test.it("each package means its own directory with a path, also when it is in the lockfile", function()
	project.write("group", {
		["left/lde.json"] = { name = "left", version = "0.1.0", dependencies = { shared = { path = "../shared" } } }, ["left/src/init.lua"] = "",
		["shared/lde.json"] = { name = "shared", version = "0.1.0" }, ["shared/src/init.lua"] = "",
	})
	const package, dir = project.create("grouped", { dependencies = {
		left = { path = "../group/left" }, shared = { path = "../group/shared" },
	} })
	install.dependencies(package)
	fs.rmdir(path.join(dir, "target"))
	install.dependencies(package)
	test.truthy(hasInstalled(dir, "shared"))
end)

test.it("optional dependencies are only there if a feature needs them", function()
	for _, name in ipairs({ "linux-only", "android-only", "extra" }) do project.create(name) end
	project.create("choosing", {
		features = { linux = { "linux-only" }, android = { "android-only" }, more = { "extra" } },
		dependencies = {
			["linux-only"] = { path = "../linux-only", optional = true }, extra = { path = "../extra", optional = true },
			["android-only"] = { path = "../android-only", optional = true },
		},
	})
	project.create("asking", { dependencies = { choosing = { path = "../choosing", features = { "more" } } } })
	const package, dir = project.create("optional", { dependencies = {
		choosing = { path = "../choosing" }, asking = { path = "../asking" },
	} })
	target.set(assert(sea.getTarget("linux-x86-64")))
	install.dependencies(package)
	test.truthy(hasInstalled(dir, "linux-only"))
	test.falsy(hasInstalled(dir, "android-only"))
	test.truthy(hasInstalled(dir, "extra"), "another package asked for it")
	test.equal(readLock(dir)["android-only"]?.optional, true)

	target.set(assert(sea.getTarget("android-aarch64-apk")))
	install.dependencies(package)
	target.set(nil)
	test.truthy(hasInstalled(dir, "android-only"))
	test.falsy(hasInstalled(dir, "linux-only"), "it would be in the bundle")
end)

test.it("a git dependency stays at its commit until it is updated", function()
	const source = project.write("monorepo", {
		["lde.json"] = { name = "monorepo", version = "0.1.0" }, ["src/init.lua"] = "return 'root'",
		["packages/inner/lde.json"] = { name = "inner", version = "0.1.0" }, ["packages/inner/src/init.lua"] = "return 1",
	})
	const first = repository(source)
	const package, dir = project.create("following", { dependencies = { inner = { git = source } } })
	const read = || -> fs.read(path.join(dir, "target", "inner", "init.lua"))
	install.dependencies(package)
	test.equal(readLock(dir).inner?.commit, first)

	fs.write(path.join(source, "packages", "inner", "src", "init.lua"), "return 2")
	const second = repository(source)
	fs.rmdir(path.join(dir, "target"))
	fs.rmdir(path.join(env.tmpdir(), "home", "git"))
	install.dependencies(package)
	test.equal(read(), "return 1")
	test.truthy(update(package, package:getDependencies()).inner?.isUpdated)
	install.dependencies(package)
	test.equal(read(), "return 2")
	test.falsy(update(package, package:getDependencies()).inner?.isUpdated)

	const dependencies = { inner = { git = source, commit = first } } ---@type table<string, lde.Dependency>
	for _, name in ipairs({ "asks", "begs", "wants" }) do
		project.create(name, { dependencies = { inner = { git = source } } })
		dependencies[name] = { path = "../" .. name }
	end
	const strict, strictDir = project.create("strict", { dependencies = dependencies })
	install.dependencies(strict)
	test.equal(readLock(strictDir).inner?.commit, first, "its own entry counts more than those of its dependencies")

	const pinned = rewrite(dir, { dependencies = { inner = { git = source, commit = first } } })
	install.dependencies(pinned)
	test.equal(read(), "return 1", "a commit in lde.json counts more than the lockfile")
	test.includes(update(pinned, pinned:getDependencies()).inner?.message or "", "pinned in lde.json")
	test.notEqual(first, second)
end)

test.it("--locked installs what is in the lockfile or nothing", function()
	const source = project.create("locked-dep")
	repository(source:getDir())
	const package, dir = project.create("locking", { dependencies = { ["locked-dep"] = { git = source:getDir() } } })
	test.includes(errorOf(|| -> install.dependencies(package, { isLocked = true })), "not pinned")
	install.dependencies(package)
	install.dependencies(package, { isLocked = true })
	const changed = rewrite(dir, { dependencies = {} })
	test.includes(errorOf(|| -> install.dependencies(changed, { isLocked = true })), "out of date")
end)

test.it("a failed build leaves no lock behind, and the lockfile as it was", function()
	project.create("slow", {}, { ["build.lua"] = "require('lde-build'):write('ok', '')" })
	const broken = project.create("broken", {}, { ["build.lua"] = "error('no luck')" })
	const package, dir = project.create("unlucky", { dependencies = { slow = { path = "../slow" }, broken = { path = "../broken" } } })
	const err = errorOf(|| -> install.dependencies(package))
	test.includes(err, "'broken'")
	test.includes(err, "no luck")
	test.falsy(fs.exists(path.join(dir, "lde.lock")))
	fs.write(path.join(broken:getDir(), "build.lua"), "")
	install.dependencies(package)
	test.truthy(hasInstalled(dir, "slow"))
end)

test.it("installs rocks with their dependencies, and reports all which are not there", function()
	project.write("home", { ["luarocks-manifest.raw"] = [[
repository = {
  outer = { ["1.0-1"] = { { arch = "rockspec" } } },
  inner = { ["2.0-1"] = { { arch = "src" }, { arch = "rockspec" } }, ["3.0-1"] = { { arch = "rockspec" } } },
  gone = { ["1.0-1"] = { { arch = "rockspec" } } }
}
]] })
	const spec = [[
		package = "%s" version = "%s" source = { url = "%s" }
		dependencies = { "lua >= 5.1", %s } build = { type = "builtin", modules = { %s = "main.lua" } }
	]]
	---@param name string
	---@param files table<string, string>
	---@return string
	local function pack(name, files)
		const file = path.join(env.tmpdir(), name .. ".tar.gz")
		test.equal(process.exec("tar", { "-czf", file, "-C", project.write(name .. "-files", files), "." }), 0)
		return assert(fs.read(file))
	end
	const host = "https://luarocks.org/"
	const innerSpec = spec:format("inner", "2.0-1", "https://x/inner.tar.gz", "", "inner")
	server.files = {
		[host .. "outer-1.0-1.rockspec"] = spec:format("outer", "1.0-1", "https://x/outer.tar.gz", '"inner < 3"', "outer"),
		[host .. "inner-2.0-1.rockspec"] = innerSpec,
		[host .. "inner-2.0-1.src.rock"] = pack("inner", { ["inner-2.0-1.rockspec"] = innerSpec, ["inner/main.lua"] = "return 'inner'" }),
		["https://x/outer.tar.gz"] = pack("outer", { ["outer-1.0/main.lua"] = "return 'outer'" }),
	}
	const package, dir = project.create("rocking", { dependencies = { outer = { luarocks = "outer" } } })
	install.dependencies(package)
	test.equal(fs.read(path.join(dir, "target", "outer.lua")), "return 'outer'")
	test.equal(fs.read(path.join(dir, "target", "inner.lua")), "return 'inner'")
	const lock = readLock(dir)
	test.deepEqual(lock.outer, { archive = "https://x/outer.tar.gz", rockspec = host .. "outer-1.0-1.rockspec" })
	test.equal(lock.inner?.archive, host .. "inner-2.0-1.src.rock")

	-- Everything is known from the lockfile and the cache.
	server.files = {}
	fs.rmdir(path.join(dir, "target"))
	install.dependencies(package, { isLocked = true })
	test.truthy(hasInstalled(dir, "outer.lua"))
	const opened = assert(require("lde-core.install.rocks").open("inner", nil, true))
	test.equal(opened:getName(), "inner")

	const failing = project.create("missing", { dependencies = { gone = { luarocks = "gone" }, archive = { archive = "https://x/none.zip" } } })
	const err = errorOf(|| -> install.dependencies(failing))
	test.includes(err, "- gone: ")
	test.includes(err, "- archive: ")
end)

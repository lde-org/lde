const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const process = require("process")
const sea = require("sea")
const server = require("tests.lib.server")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const install = require("lde-core.install")
const json = require("lde-core.base.json")
const packages = require("lde-core.package")
const project = require("tests.lib.project")
const repository = require("tests.lib.repository")
const target = require("lde-core.base.target")
const update = require("lde-core.install.update")

-- To compile takes the LuaJIT of this machine, but nothing else of it.
const luajitDir = assert(require("lde-core.native.builder").get():getLuajitPath())
env.set("LDE_HOME", path.join(env.tmpdir(), "home"))
require("lde-core.base.consent").isTrustingAll = true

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

-- The server of these tests has no compiler for Windows, and nothing here needs its other tools.
require("lde-core.native.mingw").ensureTools = || -> nil

local packed = 0

---@param files table<string, string>
---@return string # A tar.gz of them.
local function pack(files)
	packed += 1
	const file = path.join(env.tmpdir(), "packed" .. packed .. ".tar.gz")
	test.equal(process.exec("tar", { "-czf", file, "-C", project.write("packed" .. packed, files), "." }), 0)
	return assert(fs.read(file))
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

test.it("a package with a path may ask for something else, and the lockfile does not hold it back", function()
	const source = project.write("moving", { ["lde.json"] = { name = "moving", version = "0.1.0" }, ["src/init.lua"] = "return 1" })
	const first = repository(source)
	const middle = project.write("middle", { ["src/init.lua"] = "" })
	---@param commit string?
	---@param extra table<string, unknown>?
	local function ask(commit, extra)
		fs.write(path.join(middle, "lde.json"), json.encode({
			name = "middle", version = "0.1.0", dependencies = { moving = { git = source, commit = commit } }, devDependencies = extra,
		}))
	end
	ask(nil)
	const package, dir = project.create("holding", { dependencies = { middle = { path = "../middle" } } })
	install.dependencies(package)
	fs.write(path.join(source, "src", "init.lua"), "return 2")
	const second = repository(source)

	ask(nil, { something = { path = "../nowhere" } })
	install.dependencies(package)
	test.equal(readLock(dir).moving?.commit, first, "what only its own tests need changes nothing")

	fs.write(path.join(middle, "lde.json"), json.encode({
		name = "middle", version = "0.1.0", dependencies = { moving = { git = source, features = { "more" } } },
	}))
	test.falsy(pcall(install.dependencies, package, { isLocked = true }), "--locked says that it is outdated")
	install.dependencies(package)
	test.equal(readLock(dir).moving?.commit, second)
end)

test.it("a package of the registry stays the same one when its repository moves", function()
	const registry = require("lde-core.fetch.registry")
	const versions, places = {}, {} ---@type table<string, { commit: string, git: string }>, string[]
	for index, version in ipairs({ "0.1.0", "0.1.1" }) do
		const dir = project.write("place" .. index, { ["lde.json"] = { name = "moved", version = version }, ["src/init.lua"] = "return " .. index })
		places[index], versions[version] = dir, { commit = repository(dir), git = dir }
	end
	const realSync, realLookup = registry.syncRegistry, registry.lookupRegistryPackage
	registry.syncRegistry = || -> nil
	registry.lookupRegistryPackage = || -> { name = "moved", git = places[1], versions = versions } --[[@as unknown]] --[[@as lde.Portfile]]
	project.create("old-user", { dependencies = { moved = { version = "0.1.0" } } })
	const package, dir = project.create("new-user", { dependencies = { moved = { version = "0.1.1" }, ["old-user"] = { path = "../old-user" } } })
	const isDone, err = pcall(install.dependencies, package)
	registry.syncRegistry, registry.lookupRegistryPackage = realSync, realLookup
	test.truthy(isDone, isDone and "" or errors.message(err))
	test.equal(readLock(dir).moved?.git, places[2], "what the project asks for itself counts")
end)

test.it("a change in a package further down is seen, too", function()
	const _, bottom = project.create("bottom", {}, { ["build.lua"] = "require('lde-build'):write('made.txt', '')" })
	project.create("halfway", { dependencies = { bottom = { path = "../bottom" } } })
	const package, dir = project.create("top", { dependencies = { halfway = { path = "../halfway" } } })
	install.dependencies(package)
	test.truthy(install.dependencies(package).isCached)
	fs.write(path.join(bottom, "src", "init.lua"), "return 'changed'")
	test.falsy(install.dependencies(package).isCached)
	test.equal(fs.read(path.join(dir, "target", "bottom", "init.lua")), "return 'changed'")
	test.truthy(install.dependencies(package).isCached)
end)

test.it("an install after another has nothing to do, also if commands were run", function()
	for _, name in ipairs({ "noisy-a", "noisy-b" }) do
		project.create(name, {}, { ["build.lua"] = "require('lde-build'):sh('echo > made.txt')" })
	end
	const package = project.create("quiet", { dependencies = { ["noisy-a"] = { path = "../noisy-a" }, ["noisy-b"] = { path = "../noisy-b" } } })
	install.dependencies(package)
	require("lde-core.build").run(package)
	install.devDependencies(package)
	require("util.system").sleep(1100)
	test.truthy(install.dependencies(package).isCached)
end)

test.it("installs again what was deleted from the cache", function()
	project.create("deep", { dependencies = { deeper = { path = "../deeper" } } })
	project.create("deeper")
	const package, dir = project.create("cleared", { dependencies = { deep = { path = "../deep" } } })
	install.dependencies(package)
	test.truthy(install.dependencies(package).isCached)
	fs.delete(path.join(dir, "target", "deeper"))
	install.dependencies(package)
	test.truthy(hasInstalled(dir, "deeper"))
end)

test.it("what a build.lua requires can require its own dependencies", function()
	project.create("deepest", {}, { ["src/init.lua"] = "return 'deepest'" })
	project.create("between", { dependencies = { deepest = { path = "../deepest" } } }, { ["src/init.lua"] = "return require('deepest') .. ' and between'" })
	project.create("generated", { dependencies = { between = { path = "../between" } } }, {
		["build.lua"] = "require('lde-build'):write('init.lua', 'return ' .. string.format('%q', require('between')))",
	})
	const package, dir = project.create("generating", { dependencies = { generated = { path = "../generated" } } })
	install.dependencies(package)
	test.equal(fs.read(path.join(dir, "target", "generated", "init.lua")), 'return "deepest and between"')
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

--- The list of luarocks.org. It is read only once, so it has the rocks of all tests.
local function writeRocks()
	const lines = {
		'inner = { ["2.0-1"] = { { arch = "src" }, { arch = "rockspec" } }, ["3.0-1"] = { { arch = "rockspec" } } }',
	}
	for _, name in ipairs({ "outer", "gone", "beside", "forgiven", "newer", "dotted", "inside", "wrong", "renamed" }) do
		lines[#lines + 1] = name .. ' = { ["1.0-1"] = { { arch = "rockspec" } } }'
	end
	lines[#lines + 1] = 'installed = { ["1.0-1"] = { { arch = "rockspec" }, { arch = "all" } } }'
	lines[#lines + 1] = 'several = { ["1.0-1"] = { { arch = "src" }, { arch = "rockspec" } } }'
	lines[#lines + 1] = 'shared = { ["1.7-1"] = { { arch = "rockspec" } }, ["1.9-1"] = { { arch = "rockspec" } } }'
	for _, name in ipairs({ "with-header", "slow", "luarocks-build-own", "user" }) do
		lines[#lines + 1] = '["' .. name .. '"] = { ["1.0-1"] = { { arch = "src" }, { arch = "rockspec" } } }'
	end
	for _, name in ipairs({ "wants-old", "wants-new", "single", "beside-it" }) do lines[#lines + 1] = '["' .. name .. '"] = { ["1.0-1"] = { { arch = "rockspec" } } }' end
	project.write("home", { ["luarocks-manifest.raw"] = "repository = {\n" .. table.concat(lines, ",\n") .. "\n}\n" })
end

test.it("a rock in a git repository is built where LuaRocks builds it", function()
	const spec = [[
		%s package = "%s" version = "1.0-1" source = { url = "git+file://%s"%s }
		build = { type = "builtin", modules = { ["%s"] = "%s" } }
	]]
	const names = {} ---@type table<string, lde.Dependency>
	writeRocks()
	---@param name string
	---@param repositoryName string
	---@param file string # In the repository.
	---@param source string # As the rockspec says it.
	---@param more { format: string?, dir: string?, tag: string? }
	local function add(name, repositoryName, file, source, more)
		const dir = project.write(repositoryName .. ".git", { [file] = "return '" .. name .. "'" })
		repository(dir)
		const url = (jit.os == "Windows" and "/" or "") .. dir:gsub("\\", "/"):gsub("%.git$", "")
		server.files["https://luarocks.org/" .. name .. "-1.0-1.rockspec"] = spec:format(more.format or "", name, url,
			(more.dir and ', dir = "' .. more.dir .. '"' or "") .. (more.tag and ', tag = "' .. more.tag .. '"' or ""), name, source)
		names[name] = { luarocks = name }
	end
	server.files = {}
	add("beside", "beside.lua", "src/a.lua", "beside.lua/src/a.lua", {})
	add("forgiven", "forgiven.lua", "src/a.lua", "src/a.lua", {})
	add("newer", "newer.lua", "src/a.lua", "src/a.lua", { format = 'rockspec_format = "3.0"' })
	add("dotted", "dotted-repo", "src/a.lua", "dotted-repo/src/a.lua", { dir = "." })
	add("inside", "inside-repo", "deep/down/a.lua", "a.lua", { dir = "inside-repo/deep/down" })
	add("wrong", "wrong-repo", "a.lua", "a.lua", { dir = "wrong-1.0" })
	add("renamed", "renamed-repo", "a.lua", "a.lua", { tag = "master" })
	process.exec("git", { "branch", "-m", "main" }, { cwd = path.join(env.tmpdir(), "renamed-repo.git") })
	const package, dir = project.create("rocks-of-git", { dependencies = names })
	install.dependencies(package)
	for name in pairs(names) do test.equal(fs.read(path.join(dir, "target", name .. ".lua")), "return '" .. name .. "'") end

	-- The same from the lockfile.
	fs.rmdir(path.join(dir, "target"))
	install.dependencies(package)
	for name in pairs(names) do test.truthy(fs.exists(path.join(dir, "target", name .. ".lua")), name) end
end)

test.it("rocks may be installed already, have several directories, and need versions which do not fit", function()
	const host = "https://luarocks.org/"
	---@param name string
	---@param version string
	---@param build string
	---@param dependencies string?
	---@return string
	local function spec(name, version, build, dependencies)
		return ('package = "%s" version = "%s" source = { url = "https://gone/%s-%s.tar.gz", dir = "." } dependencies = { %s } build = %s')
			:format(name, version, name, version, dependencies or "", build)
	end
	const installed = spec("installed", "1.0-1", '{ type = "make" }') .. ' build_dependencies = { "nobody-has-this" }'
	const beside = spec("beside-it", "1.0-1", '{ type = "builtin", modules = { besideit = "a.lua" } }'):gsub('dir = "%."', "")
	const single = [[package = "single" version = "1.0-1" source = { url = "https://gone/raw/single.lua" }
		build = { type = "builtin", modules = { single = "single.lua" } }]]
	const several = spec("several", "1.0-1", '{ type = "builtin", modules = { several = "lib/a.lua" }, install = { lua = { ["several.page"] = "lib/page.html" } } }')
	server.files = {
		[host .. "installed-1.0-1.rockspec"] = installed,
		[host .. "installed-1.0-1.all.rock"] = pack({ ["installed-1.0-1.rockspec"] = installed, ["rock_manifest"] = "rock_manifest = {}",
			["lua/installed/part.lua"] = "return 'part'", ["bin/program"] = "print(1)" }),
		[host .. "single-1.0-1.rockspec"] = single,
		[host .. "beside-it-1.0-1.rockspec"] = beside,
		["https://gone/beside-it-1.0-1.tar.gz"] = pack({ ["beside-it-1.0-1/a.lua"] = "return 'beside'", ["other.rockspec"] = "" }),
		[host .. "packed-1.0-1.src.rock"] = pack({ ["packed-1.0-1.rockspec"] = spec("packed", "1.0-1", '{ type = "builtin", modules = { packed = "a.lua" } }'):gsub('dir = "%."', ""),
			["packed-1.0.tar.gz"] = pack({ ["packed-1.0/a.lua"] = "return 'packed'", ["other.rockspec"] = "" }) }),
		["https://gone/raw/single.lua"] = "return 'single'",
		[host .. "several-1.0-1.rockspec"] = several,
		[host .. "several-1.0-1.src.rock"] = pack({ ["several-1.0-1.rockspec"] = several, ["several.tar.gz"] = pack({ ["doc/a.txt"] = "", ["lib/a.lua"] = "return 'several'", ["lib/page.html"] = "page" }) }),
	}
	for name, range in pairs({ ["wants-old"] = "~> 1.7", ["wants-new"] = ">= 1.8" }) do
		server.files[host .. name .. "-1.0-1.rockspec"] = spec(name, "1.0-1", '{ type = "none" }', '"shared ' .. range .. '"')
		server.files["https://gone/" .. name .. "-1.0-1.tar.gz"] = pack({ ["a.txt"] = "" })
	end
	for _, version in ipairs({ "1.7-1", "1.9-1" }) do
		server.files[host .. "shared-" .. version .. ".rockspec"] = spec("shared", version, '{ type = "builtin", modules = { shared = "a.lua" } }')
		server.files["https://gone/shared-" .. version .. ".tar.gz"] = pack({ ["a.lua"] = "return '" .. version .. "'" })
	end
	const package, dir = project.create("many-rocks", { dependencies = {
		installed = { luarocks = "installed" }, several = { luarocks = "several" }, single = { luarocks = "single" }, ["beside-it"] = { luarocks = "beside-it" }, packed = { archive = host .. "packed-1.0-1.src.rock" },
		["wants-old"] = { luarocks = "wants-old" }, ["wants-new"] = { luarocks = "wants-new" }, shared = { luarocks = "shared", version = "1.7" },
	} })
	install.dependencies(package)
	test.equal(fs.read(path.join(dir, "target", "installed", "part.lua")), "return 'part'")
	test.equal(fs.read(path.join(dir, "target", "installed", "program")), "print(1)")
	test.equal(fs.read(path.join(dir, "target", "several.lua")), "return 'several'")
	test.equal(fs.read(path.join(dir, "target", "several", "page.html")), "page", "it is no module, and the rock needs it")
	test.equal(fs.read(path.join(dir, "target", "besideit.lua")), "return 'beside'", "the directory with the name of the archive is the source")
	test.equal(fs.read(path.join(dir, "target", "packed.lua")), "return 'packed'")
	test.equal(fs.read(path.join(dir, "target", "single.lua")), "return 'single'", "the source is no archive")
	test.equal(fs.read(path.join(dir, "target", "shared.lua")), "return '1.7-1'", "the project comes first")
	test.truthy(install.dependencies(package).isCached)
end)

test.it("what a failed install has put into target/ leaves with the next one", function()
	project.create("leaving", {})
	project.create("failing", {}, { ["build.lua"] = "error('no')" })
	const package, dir = project.create("half-installed", {
		dependencies = { leaving = { path = "../leaving" }, failing = { path = "../failing" } },
	})
	test.falsy(pcall(install.dependencies, package))
	const place = path.join(dir, "target", "leaving")
	test.truthy(fs.exists(place), "it is there after the failure")
	fs.write(path.join(dir, "lde.json"), '{ "name": "half-installed", "version": "0.1.0", "dependencies": {} }')
	const open = || -> assert(require("lde-core.package").open(dir))
	install.dependencies(open())
	test.falsy(fs.exists(place))

	-- Back to what was good before, after it failed.
	const good = assert(fs.read(path.join(dir, "lde.json")))
	fs.write(path.join(dir, "lde.json"), (good:gsub("{}", '{ "leaving": { "path": "../leaving" }, "failing": { "path": "../failing" } }')))
	test.falsy(pcall(install.dependencies, open()))
	fs.write(path.join(dir, "lde.json"), good)
	install.dependencies(open())
	test.falsy(fs.exists(place), "also if lde.json is as it was before")
end)

test.it("installs rocks with their dependencies, and reports all which are not there", function()
	writeRocks()

	const spec = [[
		package = "%s" version = "%s" source = { url = "%s" }
		dependencies = { "lua >= 5.1", %s } build = { type = "builtin", modules = { %s = "main.lua" } }
	]]
	const host = "https://luarocks.org/"
	const innerSpec = spec:format("inner", "2.0-1", "https://x/inner.tar.gz", "", "inner")
	server.files = {
		[host .. "outer-1.0-1.rockspec"] = spec:format("outer", "1.0-1", "https://x/outer.tar.gz", '"inner < 3"', "outer"),
		[host .. "inner-2.0-1.rockspec"] = innerSpec,
		[host .. "inner-2.0-1.src.rock"] = pack({ ["inner-2.0-1.rockspec"] = innerSpec, ["inner/main.lua"] = "return 'inner'" }),
		["https://x/outer.tar.gz"] = pack({ ["outer-1.0/main.lua"] = "return 'outer'" }),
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

test.it("what was downloaded is built once for all projects, and again if something it depends on is different", function()
	const url = "https://x/native.tar.gz"
	server.files[url] = pack({
		["native/lde.json"] = json.encode({ name = "native", version = "0.1.0", features = { extra = {} } }),
		["native/src/init.lua"] = "return 'native'",
		["native/build.lua"] = [[
			local build = require("lde-build")
			local runs = build.cacheDir .. "/runs"
			build:write(runs, (build:exists(runs) and build:read(runs) or "") .. "x")
			build:write("made.lua", "return '" .. (build:feature("extra") and "extra" or "plain") .. "'")
			if build:env("NATIVE_FAILS") == "1" then error("no") end
		]],
	})
	const caches = path.join(dirs.getCacheDir(), "builds", ".lde-cache")
	---@return integer # Of all variants.
	local function countRuns()
		local count = 0
		for entry in fs.readdir(caches) or || -> nil do
			if entry.name:find("^native%-") then count += #(fs.read(path.join(caches, entry.name, "runs")) or "") end
		end
		return count
	end
	---@param name string
	---@param features string[]?
	---@return string
	local function made(name, features)
		const package, dir = project.create(name, { dependencies = { native = { archive = url, features = features } } })
		install.dependencies(package)
		test.equal(fs.read(path.join(dir, "target", "native", "init.lua")), "return 'native'")
		return assert(fs.read(path.join(dir, "target", "native", "made.lua")))
	end

	env.set("NATIVE_FAILS", "1")
	test.includes(errorOf(|| -> made("share-failed")), "native")
	env.set("NATIVE_FAILS", "0")
	test.equal(countRuns(), 1)
	test.equal(made("share-one"), "return 'plain'")
	test.equal(made("share-two"), "return 'plain'")
	test.equal(countRuns(), 2, "the second project gets what the first one built")
	test.equal(made("share-extra", { "extra" }), "return 'extra'")
	test.equal(countRuns(), 3)
	test.equal(made("share-two"), "return 'plain'")
	env.set("CFLAGS", "-DOTHER")
	made("share-flags")
	env.set("CFLAGS")
	test.equal(countRuns(), 4, "compilers read CFLAGS")
end)

test.it("a C module of a rock is compiled once for all projects", function()
	const copy = path.join(dirs.getUserDir(), "luajit", path.basename(luajitDir))
	fs.mkdirAll(copy)
	fs.copy(luajitDir, copy)
	-- On Windows, lde would download its own compiler. The one of this machine does.
	require("lde-core.native.mingw").ensureMingw = || -> false
	server.files["https://luarocks.org/compiled-1.0-1.src.rock"] = pack({
		["compiled-1.0-1.rockspec"] = [[
			package = "compiled" version = "1.0-1" source = { url = "https://x/compiled.tar.gz" }
			build = { type = "builtin", modules = { compiled = "compiled.c" } }
		]],
		["compiled/compiled.c"] = "#include <lua.h>\n#include <lauxlib.h>\nstatic const luaL_reg none[] = { { 0, 0 } };\nint luaopen_compiled(lua_State *L) { lua_pushinteger(L, none[0].name ? 0 : 7); return 1; }",
	})
	const entry = { archive = "https://luarocks.org/compiled-1.0-1.src.rock" }
	const store = path.join(dirs.getCacheDir(), "native")
	local stored ---@type string?
	for _, name in ipairs({ "compiled-one", "compiled-two" }) do
		const package, dir = project.create(name, { dependencies = { compiled = entry } })
		install.dependencies(package)
		test.truthy(fs.exists(path.join(dir, "target", "compiled" .. (jit.os == "Windows" and ".dll" or ".so"))))
		local count, found = 0, nil ---@type integer, string?
		for item in assert(fs.readdir(store)) do
			if item.name:find("^compiled%-") then count, found = count + 1, item.name end
		end
		test.equal(count, 1)
		test.equal(stored or found, found)
		stored = found
	end
	const list = assert(fs.read(path.join(store, assert(stored), ".lde-static", "compiled" .. (jit.os == "Windows" and ".dll" or ".so") .. ".meta")))
	const object = assert(list:match("object ([^\n]+)"))
	test.truthy(fs.exists(object), "`lde compile` links it")
end)

test.it("a build backend finds what its rock needs, and may add files to install", function()
	const spec = 'package = "%s" version = "1.0-1" source = { url = "https://x/%s.tar.gz" } dependencies = { %s } build = %s'
	---@param name string
	---@param dependencies string
	---@param build string
	---@param files table<string, string>
	local function add(name, dependencies, build, files)
		const all = { [name .. "-1.0-1.rockspec"] = spec:format(name, name, dependencies, build) } ---@type table<string, string>
		for file, content in pairs(files) do all[name .. "/" .. file] = content end
		server.files["https://luarocks.org/" .. name .. "-1.0-1.rockspec"] = all[name .. "-1.0-1.rockspec"]
		server.files["https://luarocks.org/" .. name .. "-1.0-1.src.rock"] = pack(all)
	end
	add("with-header", "", '{ type = "none", install = { conf = { ["part/it.h"] = "it.h" } } }', { ["it.h"] = "#define IT 7" })
	add("slow", "", '{ type = "builtin", modules = { slow = "slow.c" } }',
		{ ["slow.c"] = "#include <lua.h>\nint luaopen_slow(lua_State *L) { lua_pushinteger(L, 7); return 1; }" })
	add("luarocks-build-own", '"slow"', '{ type = "builtin", modules = { ["luarocks.build.own"] = "own.lua" } }', { ["own.lua"] = [[
		local cfg, fs, dir, path = require("luarocks.core.cfg"), require("luarocks.fs"), require("luarocks.dir"), require("luarocks.path")
		local search, queries, manif = require("luarocks.search"), require("luarocks.queries"), require("luarocks.manif")
		return { run = function(rockspec)
			assert(fs.exists(dir.path(path.deploy_lib_dir(), "slow." .. cfg.lib_extension)), "slow is not built")
			assert(fs.exists(dir.path(rockspec.variables.LUA_INCDIR, "lua.h")), "no headers")
			local name, version, tree = search.pick_installed_rock(assert(queries.from_dep_string("with-header >= 1")))
			assert(manif.load_rock_manifest(name, version, tree).conf.part["it.h"], "not in the manifest")
			assert(fs.copy(dir.path(path.conf_dir(name, version, tree), "part/it.h"), dir.path(path.lua_dir(rockspec.name, rockspec.version), "found.lua")))
			rockspec.build.install = { bin = { tool = "tool.lua" } }
			return true
		end }
	]] })
	add("user", '"with-header", "luarocks-build-own"', '{ type = "own" }', { ["tool.lua"] = "print(1)" })
	const package, dir = project.create("own-backend", { dependencies = { user = { luarocks = "user" } } })
	install.dependencies(package)
	test.equal(fs.read(path.join(dir, "target", "found.lua")), "#define IT 7")
	test.equal(fs.read(path.join(dir, "target", "user", "tool")), "print(1)")
end)

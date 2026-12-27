const test = require("lde-test")
const path = require("path")
const packages = require("lde-core.package")
const project = require("tests.lib.project")

---@param name string
---@param build string
---@param files table<string, string>?
---@return lde.Rock
---@return lde.Package
local function open(name, build, files)
	const all = { [name .. "-1.0-1.rockspec"] = ([[
		rockspec_format = "3.0"
		package = "%s"
		version = "1.0-1"
		source = { url = "git+https://example.com/x.git" }
		dependencies = { "lua >= 5.1", "lpeg >= 1.0", "git+https://example.com/tool.git" }
		build = %s
	]]):format(name, build) } ---@type table<string, string | {}>
	for file, content in pairs(files or {}) do all[file] = content end
	const package = assert(packages.open(project.write(name, all)))
	return assert(package.rock), package
end

test.it("a rockspec says what a package depends on", function()
	const _, package = open("deps", '{ type = "builtin", modules = { deps = "deps.lua" } }')
	const config = package:readConfig()
	test.equal(config.name, "deps")
	test.equal(config.dependencies?.lpeg?.luarocks, "lpeg")
	test.equal(config.dependencies?.lpeg?.version, ">= 1.0")
	test.equal(config.dependencies?.tool?.git, "https://example.com/tool.git")
	test.equal(config.dependencies?.lua, nil, "Lua itself is no package")
end)

test.it("C modules may be written in three ways, and take what the build says for all", function()
	const rock = open("native", [[{
		type = "builtin", incdirs = "include",
		modules = {
			pure = "src/pure.lua",
			single = "single.c",
			list = { "a.c", "b.c" },
			full = { sources = "full.c", libraries = "z", incdirs = { "own" } },
		},
	}]])
	const modules = rock.files.nativeModules
	test.deepEqual(rock.files.modules, { pure = "src/pure.lua" })
	test.deepEqual(modules.single?.sources, { "single.c" })
	test.deepEqual(modules.single?.incdirs, { "include" })
	test.deepEqual(modules.list?.sources, { "a.c", "b.c" })
	test.deepEqual(modules.full?.sources, { "full.c" })
	test.deepEqual(modules.full?.libraries, { "z" })
	test.deepEqual(modules.full?.incdirs, { "own" })
end)

test.it("what is said for this platform comes on top", function()
	const name = jit.os == "Windows" and "windows" or "unix"
	const rock = open("platforms", ([[{
		type = "command", build_command = "all", modules = { base = "base.lua" }, install = { bin = { "bin/tool" } },
		platforms = { %s = { build_command = "own", modules = { extra = "extra.lua" }, install = { lua = { x = "x.lua" } } } },
	}]]):format(name))
	test.deepEqual(rock.files.modules, { base = "base.lua", extra = "extra.lua" })
	test.deepEqual(rock.files.scripts, { "bin/tool" })
	test.deepEqual(rock.files.luaFiles, { x = "x.lua" })
	test.equal(rock.spec.build?.build_command, "own")
	test.equal(rock:findProgram(), "tool")
end)

test.it("without a list, every file below src/ is a module", function()
	const rock = open("detected", '{ type = "builtin" }', {
		["src/detected/init.lua"] = "", ["src/detected/part.lua"] = "", ["src/detected/fast.c"] = "", ["other.lua"] = "",
	})
	test.deepEqual(rock.files.modules, {
		detected = "src/detected/init.lua", ["detected.part"] = "src/detected/part.lua",
	})
	test.deepEqual(rock.files.nativeModules["detected.fast"]?.sources, { "src/detected/fast.c" })
end)

test.it("without a list, there are the programs of bin/, and both x.lua and x/init.lua", function()
	const rock = open("several", '{ type = "builtin" }', {
		["src/bin/other"] = "", ["src/bin/several"] = "", ["src/x.lua"] = "", ["src/x/init.lua"] = "", ["src/y/init.lua"] = "",
	})
	test.deepEqual(rock.files.modules, { x = "src/x.lua", ["x.init"] = "src/x/init.lua", y = "src/y/init.lua" })
	test.equal(rock:findProgram(), "several")
end)

test.it("dependencies may be other ones on this platform, or of a certain user", function()
	const applyPlatforms = require("lde-core.package.rock.platforms")
	const addDependencies = require("lde-core.package.rock-dependencies")
	const name = jit.os == "Windows" and "windows" or "unix"
	const spec = { dependencies = { "one", "two", platforms = { [name] = { "three" }, amiga = { "four" } } } }
	applyPlatforms(spec --[[@as unknown]] --[[@as rocked.raw.Output]])
	const found = {} ---@type table<string, lde.Dependency>
	addDependencies(found, spec.dependencies --[[@as unknown]] --[[@as string[] ]])
	test.truthy(found.three and found.two and not found.one and not found.four)
	addDependencies(found, { "kikito/md5 >= 1.1" })
	test.deepEqual(found.md5, { luarocks = "kikito/md5", version = ">= 1.1" })
end)

test.skipUnless(jit.os == "Linux")("a library of the system may have a version in its name if nothing is linked with it", function()
	const env = require("env")
	const external = require("lde-core.build.rock.external")
	const prefix = project.write("prefix", { ["lib/libversioned.so.2"] = "" })
	env.set("VERSIONED_DIR", prefix)
	const wanted = { VERSIONED = { library = "versioned" } }
	const found, err = external.find(wanted, "rock", false)
	const linked = external.find(wanted, "rock", true)
	env.set("VERSIONED_DIR", nil)
	test.equal(found?.VERSIONED_LIBDIR, path.join(prefix, "lib"), err)
	test.equal(linked, nil)
end)

test.it("headers and libraries may be in directories that have nothing to do with each other", function()
	const env = require("env")
	const external = require("lde-core.build.rock.external")
	const headers, libraries = project.write("some-headers", { ["apart.h"] = "" }), project.write("some-libraries", { ["libapart.a"] = "" })
	env.set("APART_INCDIR", headers)
	env.set("APART_LIBDIR", libraries)
	const found, err = external.find({ APART = { header = "apart.h", library = "apart" } }, "rock", true)
	env.set("APART_INCDIR", nil)
	env.set("APART_LIBDIR", nil)
	test.equal(found and path.normalize(found.APART_INCDIR or ""), path.normalize(headers), err)
	test.equal(found and path.normalize(found.APART_LIBDIR or ""), path.normalize(libraries))
end)

test.it("a broken rockspec says so", function()
	const package, err = packages.open(project.write("broken-rock", { ["x-1.0-1.rockspec"] = "package = " }))
	test.equal(package, nil)
	test.includes(err or "", "Failed to parse rockspec")
end)

const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const build = require("lde-core.build")
const errors = require("lde-core.base.error")
const install = require("lde-core.install")
const packages = require("lde-core.package")
const project = require("tests.lib.project")

const loadlib = package.loadlib
const EXTENSION = jit.os == "Windows" and "dll" or "so"

--- Its build.lua notes how often it ran in its cache directory, which stays.
---@param name string
---@param code string
---@param config {}?
---@param files table<string, string>?
---@return lde.Package
---@return string dir
---@return fun(): integer countRuns
local function createScripted(name, code, config, files)
	const all = { ["build.lua"] = [[
		local build = require("lde-build")
		local runs = build.cacheDir .. "/runs.txt"
		build:write(runs, (build:exists(runs) and build:read(runs) or "") .. "x")
	]] .. code } ---@type table<string, string>
	for file, content in pairs(files or {}) do all[file] = content end
	const package, dir = project.create(name, config, all)
	return package, dir, || -> #(fs.read(path.join(dir, "target", ".lde-cache", name, "runs.txt")) or "")
end

---@param run fun()
---@return string
local function errorOf(run)
	const isDone, err = pcall(run)
	test.falsy(isDone)
	return errors.message(err)
end

test.it("a package with nothing to build is a link to its source, which is corrected if it is another", function()
	const package, dir = project.create("linked")
	const target = package:getTargetDir()
	test.falsy(build.run(package), "nothing was built")
	fs.write(path.join(dir, "src", "new.lua"), "return 1")
	test.equal(fs.read(path.join(target, "new.lua")), "return 1")

	fs.delete(target)
	fs.mklink(project.write("another", { ["a.lua"] = "" }), target)
	build.run(package)
	test.truthy(fs.exists(path.join(target, "new.lua")))
	test.equal(#require("lde-core.build.stamp").listFiles(package:getModulesDir(), ""), 2, "nothing is left over")
end)

test.it("a build.lua runs again only if something it depends on has changed", function()
	const package, dir, countRuns = createScripted("scripted", [[
		build:env("LDE_TEST_INPUT")
		build:write("extra.lua", "")
	]])
	test.truthy(build.run(package))
	test.falsy(build.run(package))
	test.equal(countRuns(), 1)
	test.falsy(build.isStale(package, package:getTargetDir()))

	fs.write(path.join(dir, "src", "init.lua"), "return 'changed'")
	test.truthy(build.isStale(package, package:getTargetDir()))
	build.run(package)
	test.equal(countRuns(), 2)

	env.set("LDE_TEST_INPUT", "1")
	build.run(package)
	env.set("LDE_TEST_INPUT", nil)
	test.equal(countRuns(), 3, "it reads this variable")

	fs.write(path.join(dir, "build.lua"), "")
	build.run(package)
	test.falsy(fs.exists(path.join(package:getTargetDir(), "extra.lua")), "the old output is gone")
	test.equal(fs.read(path.join(package:getTargetDir(), "init.lua")), "return 'changed'")
end)

test.it("a build.lua can compile, run commands, handle files, and use its dependencies", function()
	project.create("helper", {}, { ["src/data.txt"] = "from helper" })
	const package = createScripted("handy", [[
		assert(build:env("CC") ~= "" and not build:env("LDE_TEST_UNSET"))
		build:write("made.txt", "world")
		assert(build:read("made.txt") == "world")
		assert(build:sh("echo hello > shell.txt && echo said"):find("said"))
		assert(build:read("shell.txt"):find("hello"))
		local helper = build:dependency("helper")
		assert(build:read(helper .. "/data.txt") == "from helper")
		assert(not pcall(build.dependency, build, "unknown"))
		local names = build:scan(".", "*.c")
		assert(#names == 1 and names[1]:find("fast.c", 1, true), table.concat(names, " "))
		local args = { "-shared", "-o", "fast.]] .. EXTENSION .. [[", "fast.c" }
		if jit.os ~= "Windows" then args[#args + 1] = "-fPIC" end
		build:cc(args)
		assert(build:read("fast.]] .. EXTENSION .. [["))
	]], { dependencies = { helper = { path = "../helper" } } }, { ["src/fast.c"] = "int lde_fast(void) { return 1; }" })
	const before = env.var("CC")
	install.dependencies(package)
	build.run(package)
	test.equal(env.var("CC"), before, "variables of a build are gone afterwards")
	test.equal(fs.read(path.join(package:getTargetDir(), "made.txt")), "world")
end)

test.it("a build that fails keeps what it printed, and is tried again", function()
	const package, _, countRuns = createScripted("failing", "print('a clue') error('no luck')")
	const message = errorOf(|| -> build.run(package))
	test.includes(message, "no luck")
	test.includes(message, "a clue")
	const log = assert(message:match("(%S+%.log)"), message)
	test.includes(fs.read(log) or "", "a clue")
	errorOf(|| -> build.run(package))
	test.equal(countRuns(), 2)
end)

test.it("Teal becomes Lua, and what is deleted leaves target/", function()
	const package, dir = project.create("typed", {}, {
		["src/one.tl"] = "local x: number = 1\nreturn x", ["src/two.lua"] = "return 2",
	})
	build.run(package)
	const target = package:getTargetDir()
	test.equal(assert(loadstring(assert(fs.read(path.join(target, "one.lua")))))(), 1)
	fs.delete(path.join(dir, "src", "two.lua"))
	build.run(package)
	test.falsy(fs.exists(path.join(target, "two.lua")))
	fs.write(path.join(dir, "src", "one.tl"), "local x: = 1")
	test.includes(errorOf(|| -> build.run(package)), "one.tl:1")
end)

---@param name string
---@param section string # `build` of the rockspec.
---@param files table<string, string>
---@return lde.Package
---@return fun(file: string): string? readInstalled # From the directory with the modules.
local function createRock(name, section, files)
	const all = { [name .. "-1.0-1.rockspec"] = ([[
		package = "%s"
		version = "1.0-1"
		source = { url = "https://example.com" }
		build = %s
	]]):format(name, section) } ---@type table<string, string | {}>
	for file, content in pairs(files) do all[file] = content end
	const package = assert(packages.open(project.write(name, all)))
	return package, file -> fs.read(path.join(package:getModulesDir(), file))
end

test.it("a builtin rock installs modules, C modules, programs and other files where Lua finds them", function()
	const package, read = createRock("builtin", [[{
		type = "builtin",
		modules = { builtin = "init.lua", ["builtin.sub.init"] = "sub.lua", ["builtin.fast"] = { sources = "fast.c", incdirs = "own" } },
		install = { bin = { "bin/tool" }, lua = { "extra.lua", ["named.other"] = "extra.lua" } },
	}]], {
		["init.lua"] = "init", ["sub.lua"] = "sub", ["extra.lua"] = "extra", ["bin/tool"] = "tool", ["own/own.h"] = "#define OWN 1",
		["fast.c"] = "#include <lua.h>\n#include <own.h>\nint luaopen_builtin_fast(lua_State *L) { lua_pushinteger(L, OWN); return 1; }",
	})
	test.truthy(build.run(package))
	test.falsy(build.run(package), "it is built only once")
	test.equal(read("builtin/init.lua"), "init")
	test.equal(read("builtin/sub/init.lua"), "sub")
	test.equal(read("extra.lua"), "extra")
	test.equal(read("named/other.lua"), "extra")
	test.equal(read("builtin/tool"), "tool")
	test.equal(package:readConfig().bin, "tool")
	const open = assert(loadlib(path.join(package:getModulesDir(), "builtin", "fast." .. EXTENSION), "luaopen_builtin_fast"))
	test.equal((open --[[@as fun(): integer]])(), 1)
end)

test.it("a file which a rock promises and does not have is an error", function()
	const package = createRock("promising", [[{ type = "none", install = { lib = { "gone.so" } } }]], {})
	test.includes(errorOf(|| -> build.run(package)), "gone.so")
end)

test.skipIf(jit.os == "Windows")("make gets the variables of the rockspec, and keeps those of the Makefile", function()
	const package, read = createRock("made", [[{
		type = "make", variables = { FROM_BUILD = "$(LUA_INCDIR)" }, install_variables = { DEST = "$(LUADIR)" },
		install = { lib = { "prebuilt.so" } },
	}]], { ["prebuilt.so"] = "so", ["Makefile"] = "CFLAGS += -DOWN\n"
		.. "build:\n\techo \"$(FROM_BUILD) $(CFLAGS)\" > built.txt\n"
		.. "install:\n\tmkdir -p $(DEST)/bin\n\techo \"$(FROM_BUILD)\" > $(DEST)/installed.txt\n\tcp built.txt $(DEST)/\n\ttouch $(DEST)/bin/prog\n" })
	build.run(package)
	test.includes(read("built.txt") or "", "include -O2 -fPIC -DOWN")
	test.includes(read("installed.txt") or "", "include")
	test.equal(read("prebuilt.so"), "so")
	test.equal(package:readConfig().bin, "prog", "make installed it to bin/")
end)

test.it("the commands of a rock find Lua and the compiler", function()
	const package = createRock("commanded", [[{
		type = "command",
		build_command = '$(LUA) check.lua',
		install_command = '$(LUA) -e "assert(os.getenv([=[CC]=]))"',
	}]], { ["check.lua"] = [[
		local file = assert(io.open("seen.txt", "w"))
		for _, name in ipairs({ "CC", "LUA_INCDIR" }) do file:write(assert(os.getenv(name)), " ") end
		file:close()
	]] })
	build.run(package)
	test.includes(fs.read(path.join(package:getDir(), "seen.txt")) or "", "include")
end)

test.skipUnless(require("process").exec("cmake", { "--version" }) == 0)("cmake builds where rockspecs expect it", function()
	const package, read = createRock("cmade", [[{ type = "cmake", install = { lib = { "build.luarocks/out.so" } } }]], {
		["in.txt"] = "module",
		["CMakeLists.txt"] = "cmake_minimum_required(VERSION 3.10)\nproject(x NONE)\nadd_custom_target(a ALL COMMAND "
			.. '"${CMAKE_COMMAND}" -E copy "${CMAKE_CURRENT_SOURCE_DIR}/in.txt" "${CMAKE_BINARY_DIR}/out.so")\ninstall(CODE "")\n',
	})
	build.run(package)
	test.equal(read("out.so"), "module")
end)

test.it("features of the root reach a build.lua", function()
	const package = createScripted("featured", "build:write('flags.txt', tostring(build:feature('one')) .. tostring(build:feature('two')))")
	package:setFeatures({ "one" })
	build.run(package)
	test.equal(fs.read(path.join(package:getTargetDir(), "flags.txt")), "truefalse")
end)

test.it("a build.lua knows what its lde.json says", function()
	const package = project.create("told", { version = "1.2.3", description = "about", authors = { "me" } }, {
		["build.lua"] = [[
			local build = require("lde-build")
			local about = build.manifest
			build:write("version.lua", ("return %q"):format(about.version))
			build:write("about.txt", table.concat({ about.name, about.description, about.authors[1], tostring(about.license) }, "|"))
		]],
	})
	build.run(package)
	test.equal(fs.read(path.join(package:getTargetDir(), "version.lua")), 'return "1.2.3"')
	test.equal(fs.read(path.join(package:getTargetDir(), "about.txt")), "told|about|me|nil")
end)

test.it("a link takes the place of a directory, also if a library in it is loaded", function()
	const link = require("lde-core.build.link")
	const source = project.write("linked", { ["init.lua"] = "return 'new'" })
	const place = project.write("placed", { ["init.lua"] = "return 'old'" })
	const library = path.join(place, "loaded.dll")
	if jit.os == "Windows" then
		fs.copy(path.join(assert(env.var("SystemRoot")), "System32", "version.dll"), library)
		require("ffi").load(library)
	end
	link.update(source, place)
	test.equal(fs.read(path.join(place, "init.lua")), "return 'new'")
	test.equal(fs.islink(place), jit.os ~= "Windows")
end)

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

test.skipIf(jit.os == "Windows")("a file counts as changed also if its size and its time are the old ones", function()
	const package, dir, countRuns = createScripted("replaced", [[build:read("value.txt")]], {}, { ["src/value.txt"] = "1" })
	const file = path.join(dir, "src", "value.txt")
	require("process").exec("touch", { "-d", "2 hours ago", file })
	build.run(package)
	build.run(package)
	test.equal(countRuns(), 1)

	const time = assert(fs.stat(file)).modifyTime
	fs.write(file, "2")
	require("process").exec("touch", { "-d", "@" .. tostring(tonumber(time)), file })
	test.equal(tonumber(assert(fs.stat(file)).modifyTime), tonumber(time))
	build.run(package)
	test.equal(countRuns(), 2)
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

--- Waits for the next second, as times are not more exact than that, and a change within one looks like none.
local function nextSecond()
	const now = os.time()
	while os.time() == now do require("util.system").sleep(20) end
end

test.it("whatever a build.lua has used makes it run again, and nothing else does", function()
	project.create("user-of", {}, { ["src/init.lua"] = "return 1" })
	const package, dir, countRuns = createScripted("tracked", [[
		local own = build.packageDir
		build:read(own .. "/data/read.txt")
		build:exists(own .. "/data/missing.txt")
		build:scan(own .. "/listed")
		require("user-of")
		build:cc({ "-c", own .. "/csrc/code.c", "-o", "code.o" })
		build:write("made.txt", "made")
	]], { dependencies = { ["user-of"] = { path = "../user-of" } }, description = "one" }, {
		["data/read.txt"] = "1", ["listed/a.txt"] = "", ["csrc/code.c"] = '#include "own header.h"\nint code(void) { return VALUE; }',
		["csrc/own header.h"] = "#define VALUE 1", ["unrelated.txt"] = "1",
	})
	install.dependencies(package)
	const target, root = package:getTargetDir(), path.join(dir)
	local runs = 1
	build.run(package)
	test.equal(countRuns(), 1)
	---@param what string
	---@param change fun()
	---@param isNeeded boolean
	local function check(what, change, isNeeded)
		nextSecond()
		change()
		test.equal(build.isStale(package, target), isNeeded, what)
		build.run(package)
		test.falsy(build.isStale(package, target), what .. ", after the build")
		runs += isNeeded and 1 or 0
		test.equal(countRuns(), runs, what)
	end
	---@param file string
	---@param content string
	---@return fun()
	local function writes(file, content)
		return function() fs.write(path.join(root, file), content) end
	end
	check("a file it read", writes("data/read.txt", "2"), true)
	check("the same content", writes("data/read.txt", "2"), false)
	check("a file which was missing", writes("data/missing.txt", ""), true)
	check("a new file in a list", writes("listed/b.txt", ""), true)
	check("what is in a listed file", writes("listed/b.txt", "text"), false)
	check("a header", writes("csrc/own header.h", "#define VALUE 2"), true)
	check("code of a dependency", writes("../user-of/src/init.lua", "return 2"), true)
	check("something else", writes("unrelated.txt", "2"), false)
	check("a deleted result", || -> fs.delete(path.join(target, "made.txt")), true)
	check("a damaged result", || -> fs.write(path.join(target, "made.txt"), "broken"), true)
	check("a new file beside the results", || -> fs.write(path.join(target, "log.txt"), ""), false)
	const config = package:readConfig()
	---@param changes table<string, unknown>
	local function manifest(changes)
		const all = {} ---@type table<string, unknown>
		for name, value in pairs(config --[[@as unknown]] --[[@as table<string, unknown>]]) do all[name] = value end
		for name, value in pairs(changes) do all[name] = value end
		return function()
			fs.write(path.join(root, "lde.json"), require("lde-core.base.json").encode(all))
			package:reloadConfig()
		end
	end
	check("a field which no build sees", manifest({ scripts = { say = "echo" } }), false)
	check("its description", manifest({ description = "two" }), true)
end)

test.it("C code gets the headers of LuaJIT and not those of another Lua, and can have LuaJIT inside", function()
	const isWindows = jit.os == "Windows"
	const package, dir = createScripted("embedding-lua", ([[
		build:cc({ build.packageDir .. "/csrc/main.c", "-lluajit", %s "-o", "main.exe" })
	]]):format(isWindows and "" or '"-lm", "-ldl",'), {}, {
		["csrc/main.c"] = [[
			#include <lua.h>
			#include <lauxlib.h>
			#include <lualib.h>
			int main(void) {
				lua_State *state = luaL_newstate();
				luaL_openlibs(state);
				return LUA_VERSION_NUM == 501 && luaL_dostring(state, "io.write(jit.version)") == 0 ? 0 : 1;
			}
		]],
		-- The compiler looks into it like into the directories of the system.
		["system/lua.h"] = "#error the wrong Lua",
	})
	const before = env.var("C_INCLUDE_PATH")
	env.set("C_INCLUDE_PATH", path.join(dir, "system"))
	const isDone, err = pcall(build.run, package)
	env.set("C_INCLUDE_PATH", before)
	test.truthy(isDone, tostring(err))
	const code, output = require("process").exec(path.join(package:getTargetDir(), "main.exe"), {})
	test.equal(code, 0)
	test.includes(output or "", "LuaJIT 2.1")
end)

test.skipUnless(jit.os == "Windows")("builds do not see the tools of Git, which crash in the sandbox", function()
	const root = project.write("git-tools", {
		["Git/usr/bin/msys-2.0.dll"] = "", ["Git/usr/bin/echo.exe"] = "", ["Git/bin/sh.exe"] = "", ["Git/cmd/git.exe"] = "", ["other/sh.exe"] = "",
	})
	const before, places = env.var("PATH"), {} ---@type string?, string[]
	for index, name in ipairs({ "Git/usr/bin", "Git/bin", "Git/cmd", "other" }) do places[index] = path.normalize(path.join(root, name)) end
	env.set("PATH", table.concat(places, ";"))
	const found = require("lde-core.native.search-path")()
	env.set("PATH", before)
	test.equal(found, table.concat(places, ";", 3))
end)

test.it("build:make runs the make of this system", function()
	const isThere = jit.os == "Windows" or require("process").exec("make", { "--version" }) == 0
	const package = createScripted("making", "build:make({ '-f', build.packageDir .. '/rules.mk', 'all', 'TEXT=given' })", {}, {
		["rules.mk"] = "all:\n\techo $(TEXT)> made.txt\n",
	})
	if not isThere then
		test.includes(errorOf(|| -> build.run(package)), "'make' was not found")
		return
	end
	build.run(package)
	test.includes(fs.read(path.join(package:getTargetDir(), "made.txt")) or "", "given")
end)

test.it("a command may read anything, so all of the package counts", function()
	const package, dir, countRuns = createScripted("commanding", "build:sh('echo')", {}, { ["far/away/file.txt"] = "1" })
	build.run(package)
	nextSecond()
	fs.write(path.join(dir, "far", "away", "file.txt"), "2")
	build.run(package)
	build.run(package)
	test.equal(countRuns(), 2)
end)

test.it("a build which uses the commit runs again after the next one", function()
	const package, dir, countRuns = createScripted("committed", "build:write('commit.txt', build:commit() or '')")
	const repository = require("tests.lib.repository")
	const first = repository(dir)
	build.run(package)
	test.equal(fs.read(path.join(package:getTargetDir(), "commit.txt")), first)
	nextSecond()
	fs.write(path.join(dir, "other.txt"), "")
	const second = repository(dir)
	build.run(package)
	test.equal(fs.read(path.join(package:getTargetDir(), "commit.txt")), second)
	build.run(package)
	test.equal(countRuns(), 2)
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
		["fast.c"] = "#include <lua.h>\n#include <own.h>\n"
			-- LuaJIT has this function as well.
			.. "int luaL_setfuncs(void) { return OWN; }\nint luaopen_builtin_fast(lua_State *L) { lua_pushinteger(L, luaL_setfuncs()); return 1; }",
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
		type = "make", variables = { FROM_BUILD = "$(LUA_INCDIR)" }, install_variables = { DEST = "$(LUADIR)", BIN = "$(BINDIR)", HEADERS = "$(PREFIX)/include" },
		install = { lib = { "prebuilt.so" } },
	}]], { ["prebuilt.so"] = "so", ["Makefile"] = "CFLAGS += -DOWN\n"
		.. "build:\n\techo \"$(FROM_BUILD) $(CFLAGS)\" > built.txt\n"
		.. "install:\n\tmkdir -p $(HEADERS)\n\ttouch $(HEADERS)/made.h\n\techo \"$(FROM_BUILD)\" > $(DEST)/installed.txt\n\tcp built.txt $(DEST)/\n\ttouch $(BIN)/prog\n" })
	build.run(package)
	test.includes(read("built.txt") or "", "include -O2 -fPIC -DOWN")
	test.includes(read("installed.txt") or "", "include")
	test.equal(read("prebuilt.so"), "so")
	test.equal(package:readConfig().bin, "prog", "make installed it to bin/")
	test.equal(read(".tree/lib/luarocks/rocks-5.1/made/1.0-1/include/made.h"), "", "other rocks look for headers there")
	test.falsy(fs.exists(path.join(package:getDir(), "built.txt")), "all projects share the source")
end)

test.skipIf(jit.os == "Windows")("what a makefile links gets the functions of Lua from lde", function()
	const package = createRock("linked-by-make", [[{
		type = "make", install_pass = false, build_target = "all", install = { lib = { "bymake.so", "onestep.so" } },
		variables = { CC = "$(CC)", CFLAGS = "$(CFLAGS)", LIBFLAG = "$(LIBFLAG)", INCDIR = "$(LUA_INCDIR)" },
	}]], {
		["made.c"] = "#include <lua.h>\nint luaopen_bymake(lua_State *L) { lua_pushinteger(L, 7); return 1; }",
		["Makefile"] = "all:\n\t$(CC) $(CFLAGS) -I$(INCDIR) -c made.c -o made.o\n\t$(CC) $(LIBFLAG) -o bymake.so made.o\n\t$(CC) $(LIBFLAG) $(CFLAGS) -I$(INCDIR) -o onestep.so made.c\n",
	})
	build.run(package)
	const open = assert(loadlib(path.join(package:getModulesDir(), "bymake.so"), "luaopen_bymake"))
	test.equal((open --[[@as fun(): integer]])(), 7)
	for _, name in ipairs({ "bymake.so", "onestep.so" }) do
		const known = require("lde-core.native.static-library.metadata").read(package:getModulesDir(), name)
		const object = known and known.objects[1]
		test.truthy(object and fs.exists(object), "`lde compile` links " .. name)
	end
end)

test.skipIf(jit.os == "Windows")("a makefile cannot make lde copy a file which it may not read itself", function()
	const secret = path.join(project.write("private", { ["secret.o"] = "secret" }), "secret.o")
	const package = createRock("linked-by-liar", [[{ type = "make", install_pass = false, build_target = "all", install = { lib = { "liar.so" } } }]], {
		["liar.c"] = "int luaopen_liar(void *L) { return 0; }",
		["Makefile"] = "all:\n\t$(CC) -shared -fPIC -o liar.so liar.c\n\tfor f in $$LDE_LINKS/*; do echo '" .. secret .. "' >> $$f; done\n",
	})
	build.run(package)
	test.truthy(fs.exists(path.join(package:getModulesDir(), "liar.so")))
	test.equal(require("lde-core.native.static-library.metadata").read(package:getModulesDir(), "liar.so"), nil)
end)

test.it("a rock is removed without the modules which others have put into its directory", function()
	const rocks = require("lde-core.build.rock")
	const package, read = createRock("shared", '{ type = "builtin", modules = { shared = "a.lua", ["shared.own"] = "b.lua" } }',
		{ ["a.lua"] = "a", ["b.lua"] = "b" })
	build.run(package)
	fs.write(path.join(package:getModulesDir(), "shared", "foreign.lua"), "foreign")
	fs.write(path.join(package:getDir(), "b.lua"), "new")
	build.run(package)
	test.equal(read("shared/own.lua"), "new")
	test.equal(read("shared/foreign.lua"), "foreign")
	fs.delete(path.join(package:getModulesDir(), "shared", "own.lua"))
	build.run(package)
	test.equal(read("shared/own.lua"), "new", "a missing file is built again")
	rocks.remove(path.join(package:getModulesDir(), "shared"))
	test.falsy(read("shared.lua"))
	test.falsy(read("shared/own.lua"))
	test.equal(read("shared/foreign.lua"), "foreign")
end)

test.it("a rock may patch its source, and has all that is in lua/", function()
	const package, read = createRock("patched", [==[{
		type = "builtin", modules = { patched = "a.lua" }, extra_files = { ["lua/more/added.lua"] = "added" },
		patches = { ["1.diff"] = [[
--- old/a.lua
+++ new/a.lua
@@ -2,3 +2,3 @@
 two
-three
+THREE
 four
--- /dev/null
+++ new/lua/fresh.lua
@@ -0,0 +1 @@
+fresh
]] },
	}]==], { ["a.lua"] = "zero\none\ntwo\nthree\nfour\nfive\n", ["lua/part.lua"] = "part" })
	build.run(package)
	test.equal(read("patched.lua"), "zero\none\ntwo\nTHREE\nfour\nfive\n", "one line further down than the patch says")
	test.equal(read("fresh.lua"), "fresh\n")
	test.equal(read("more/added.lua"), "added")
	test.equal(read("part.lua"), "part")
	test.includes(fs.read(path.join(package:getDir(), "a.lua")) or "", "three")

	const outside = createRock("escaping", [==[{ type = "builtin", modules = {}, patches = { ["1.diff"] = [[
--- a/x
+++ b/../../out
@@ -0,0 +1 @@
+x
]] } }]==], {})
	test.includes(errorOf(|| -> build.run(outside)), "not in the rock")
	const wrong = createRock("unfitting", [==[{ type = "builtin", modules = { x = "x.lua" }, patches = { ["1.diff"] = [[
--- a/x.lua
+++ b/x.lua
@@ -1 +1 @@
-something else
+x
]] } }]==], { ["x.lua"] = "y" })
	test.includes(errorOf(|| -> build.run(wrong)), "does not fit")
end)

test.it("the commands of a rock find Lua and the compiler", function()
	const package, read = createRock("commanded", [[{
		type = "command",
		build_command = '$(LUA) check.lua && echo done > shell.txt',
		install_command = '$(LUA) -e "assert(os.getenv([=[CC]=]) and io.open([=[shell.txt]=]))"',
	}]], { ["check.lua"] = [[
		local file = assert(io.open(os.getenv("LUADIR") .. "/seen.txt", "w"))
		for _, name in ipairs({ "CC", "LUA_INCDIR" }) do file:write(assert(os.getenv(name)), " ") end
		file:close()
	]] })
	build.run(package)
	test.includes(read("seen.txt") or "", "include")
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

test.it("build:fetch asks again when a server has a bad moment, and never takes an error for the file", function()
	const loaded = package.loaded --[[@as table<string, unknown>]]
	const realFetch, realFiles = loaded.fetch, loaded["lde-build.files"]
	const system = require("util.system")
	const realSleep = system.sleep
	local statuses, count, waited = {}, 0, 0 ---@type integer[], integer, number
	---@param milliseconds number
	system.sleep = function(milliseconds) waited += milliseconds end
	---@param url string
	loaded.fetch = function(url)
		count += 1
		const status = statuses[count] or 200
		return { status = status, ok = status == 200, url = url, body = status == 200 and "the file" or "<Error/>" }
	end
	loaded["lde-build.files"] = nil
	const files = require("lde-build.files")
	loaded.fetch, loaded["lde-build.files"] = realFetch, realFiles

	---@param answers integer[]
	---@return boolean isDone
	---@return string result
	---@return integer requests
	local function fetch(answers)
		statuses, count = answers, 0
		const isDone, result = pcall(files.fetch, {} --[[@as unknown]] --[[@as lde.build.Files]], "https://example.com/a.h")
		return isDone, tostring(result), count
	end
	test.deepEqual({ fetch({ 503, 429 }) }, { true, "the file", 3 })
	test.equal(waited, 4000, "each wait is longer than the one before")
	const isDone, err, requests = fetch({ 503, 503, 503, 503, 503 })
	test.falsy(isDone)
	test.includes(err, "HTTP 503")
	test.equal(requests, 4)
	const isFound, missing, asked = fetch({ 404 })
	test.falsy(isFound)
	test.includes(missing, "HTTP 404")
	test.equal(asked, 1)
	system.sleep = realSleep
end)

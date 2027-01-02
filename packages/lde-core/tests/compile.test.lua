const test = require("lde-test")
const env = require("env")
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")
const process = require("process")
const sea = require("sea")
const builder = require("lde-core.native.builder")
const compile = require("lde-core.compile")
const errors = require("lde-core.base.error")
const project = require("tests.lib.project")
const subsystem = require("lde-core.compile.subsystem")

const IS_WINDOWS = jit.os == "Windows"

--- A C module for Lua which returns a number.
---@param name string
---@param number integer
---@return string
local function cModule(name, number)
	return ([[
		#include <stddef.h>
		#ifdef _WIN32
		#define EXPORT __declspec(dllexport)
		#else
		#define EXPORT
		#endif
		typedef struct lua_State lua_State;
		extern void lua_pushinteger(lua_State *L, ptrdiff_t n);
		EXPORT int %s_marker = %d;
		EXPORT int luaopen_%s(lua_State *L) { lua_pushinteger(L, %d); return 1; }
	]]):format(name, number, name, number)
end

--- A build.lua which compiles src/<source>.c to a library.
---@param source string
---@param library string
---@return string
local function compileWith(source, library)
	return ([[
		local args = { "-shared", "-o", "%s.%s", "%s.c" }
		if jit.os ~= "Windows" then args[#args + 1] = "-fPIC" end
		require("lde-build"):cc(args)
	]]):format(library, IS_WINDOWS and "dll" or jit.os == "OSX" and "dylib" or "so", source)
end

--- Runs a program without a place for temporary files.
---@param executable string
---@param args string[]?
---@return string output
local function run(executable, args)
	const none = path.join(env.tmpdir(), "none")
	const code, output, err = process.exec(executable, args or {}, { env = { TMPDIR = none, TEMP = none, TMP = none } })
	test.equal(code, 0, err)
	return (output or ""):gsub("\r", "")
end

---@param targetName string?
---@return string?
local function findTarget(targetName)
	for name, target in pairs(sea.targets) do
		const isPlain = not target.kind and not target.android and not target.ios and target.libc ~= "android"
		if isPlain and builder.get():isHostTarget(target) == (targetName == "host") and name ~= targetName then return name end
	end
	return nil
end

test.it("a program has its arguments, its modules and its C code in one file", function()
	project.write("rock", {
		["rock-1.0-1.rockspec"] = [[
			package = "rock" version = "1.0-1" source = { url = "x" }
			build = { type = "builtin", modules = { rock = "rock.c", ["named.init"] = "named.lua" } }
		]],
		["rock.c"] = cModule("rock", 5), ["named.lua"] = "return 'named'",
	})
	project.create("bridge", {}, { ["src/code.c"] = cModule("bridge_native", 7), ["build.lua"] = compileWith("code", "native") })
	project.create("other", {}, { ["src/code.c"] = "int other_double(int n) { return n * 2; }", ["build.lua"] = compileWith("code", "libother") })
	const package, dir = project.create("program", { bin = "main.lua", dependencies = {
		rock = { path = "../rock" }, bridge = { path = "../bridge" }, other = { path = "../other" },
	} }, { ["src/main.lua"] = [[
		local ffi = require("ffi")
		print(select("#", ...), arg[1], arg[0], ...)
		print(require("rock"), require("bridge.native"), require("named") == require("named.init"))
		ffi.cdef("int other_double(int n); extern int bridge_native_marker;")
		print(ffi.load("libother").other_double(21), ffi.load("bridge.native").bridge_native_marker, ffi.load("libother") == ffi.C)
	]] })
	const executable = path.join(dir, "program" .. (IS_WINDOWS and ".exe" or ""))
	fs.move(compile(package, findTarget("host")), executable)
	test.equal(run(executable, { "one", "two" }),
		"2\tone\t" .. executable .. "\tone\ttwo\n5\t7\ttrue\n42\t7\ttrue\n")
end)

test.it("a library of which only the file is known is unpacked when the program starts", function()
	const extension = IS_WINDOWS and "dll" or jit.os == "OSX" and "dylib" or "so"
	const package, dir = project.create("embedding", {}, {
		["src/init.lua"] = "local ffi = require('ffi') ffi.cdef('int hidden_five(void);') print(ffi.load('embedding.hidden').hidden_five())",
		["src/hidden.c"] = "int hidden_five(void) { return 5; }",
		["build.lua"] = [[
			local build = require("lde-build")
			local flags = jit.os == "Windows" and "" or " -fPIC"
			build:sh(build.gccBin .. " -shared -o hidden.]] .. extension .. [[ hidden.c" .. flags)
		]],
	})
	const code, output, err = process.exec((compile(package)), {})
	test.equal(code, 0, err)
	test.includes(output or "", "5")
	test.truthy(dir)
end)

test.skipIf(process.exec("clang", { "--version" }) ~= 0)("builds dependencies for the target", function()
	const package, dir = project.create("crossing", {}, {
		["build.lua"] = "local build = require('lde-build') build:write('target.txt', build.target .. '\\n' .. build:cc({ '-dumpmachine' }))",
	})
	const home = env.var("LDE_HOME")
	env.set("LDE_HOME", path.join(env.tmpdir(), "home"))
	const first = assert(findTarget())
	const names = { first, assert(findTarget(first)) } ---@type string[]
	for _, name in ipairs(names) do
		const target = assert(sea.getTarget(name))
		-- An include/lua.h is all that sea looks for, so it downloads nothing.
		const place = "libluajit-" .. target.platform .. "-" .. target.arch .. (target.libc and "-" .. target.libc or "")
		project.write(path.join("home", "luajit", place), { ["include/lua.h"] = "" })
		-- There may be no compiler that links for it, but the build script runs before.
		pcall(compile, package, name)
		const found = assert(fs.read(path.join(dir, "target", "crossing", "target.txt")), name)
		test.equal(found:match("^[^\n]*"), target.triple)
		test.includes(found:match("\n(.*)") or "", target.arch == "aarch64" and "aarch64" or "x86_64")
	end
	env.set("LDE_HOME", home)
end)

test.it("says what is wrong before it builds anything", function()
	const package, dir = project.create("wrong", {}, { ["build.lua"] = "error('it was built')" })
	const cases = { ["nothing"] = "Unknown compile target 'nothing'" } ---@type table<string, string>
	if jit.os ~= "OSX" then cases["ios-aarch64-app"] = "require macOS" end
	for name, message in pairs(cases) do
		const isDone, err = pcall(compile, package, name)
		test.falsy(isDone)
		test.includes(errors.message(err), message)
	end
	const unknown = project.create("unknown", { windows = { subsystem = "gui" } }, { ["build.lua"] = "error('it was built')" })
	const isBuilt, problem = pcall(compile, unknown)
	test.falsy(isBuilt)
	test.includes(errors.message(problem), 'is "console" or "windows", not "gui"')
	fs.delete(path.join(dir, "build.lua"))
	const lost = project.create("lost", { bin = "gone.lua" })
	const isDone, err = pcall(compile, lost)
	test.falsy(isDone)
	test.includes(errors.message(err), "no entry module 'lost.gone'")
end)

test.it("only a program for Windows is linked for a subsystem", function()
	const windows, linux = assert(sea.getTarget("windows-x86-64")), assert(sea.getTarget("linux-x86-64"))
	const plain = project.create("plain", {})
	const windowed = project.create("windowed", { windows = { subsystem = "windows" } })
	test.falsy(subsystem.getFlag(plain, windows))
	test.falsy(subsystem.getFlag(windowed, linux))
	test.equal(subsystem.getFlag(windowed, windows), "-Wl,--subsystem,windows")
end)

--- What Windows reads in an executable: 2 for a program with windows, 3 for one with a console.
---@param file string
---@return integer
local function readSubsystem(file)
	const content = assert(fs.read(file))
	const low, high = content:byte(0x3c + 1, 0x3c + 2)
	const header = low + high * 256
	test.equal(content:sub(header + 1, header + 4), "PE\0\0")
	return (content:byte(header + 0x5c + 1))
end

test.skipIf(not IS_WINDOWS)("a program says whether it needs a console, and runs either way", function()
	for wanted, number in pairs({ windows = 2, console = 3 }) do
		const package = project.create("with-" .. wanted, { windows = { subsystem = wanted } }, { ["src/init.lua"] = "print('it runs')" })
		const executable = compile(package)
		test.equal(readSubsystem(executable), number)
		test.equal(run(executable), "it runs\n")
	end
	const plain = project.create("without", {})
	test.equal(readSubsystem(compile(plain)), 3)
end)

--- Loads a library which was made of `source`.
---@param name string
---@param source string
---@param file string?
---@return string place
local function loadShared(name, source, file)
	const package, dir = project.create(name, {}, { ["src/" .. (file or "init.lua")] = source })
	if file then fs.delete(path.join(dir, "src", "init.lua")) end
	const place = path.join(dir, name .. (IS_WINDOWS and ".dll" or ".so"))
	fs.move(compile(package, nil, { isShared = true }), place)
	return place
end

test.it("a shared library runs its program at the first call, and hands over all types", function()
	const place = loadShared("exporting", [[
		starts = (starts or 0) + 1
		---@export "C" shared_test_add fn(a: u32, b: u32): u32
		local function add(a, b) return a + b end
		---@export "C" shared_test_starts fn(): i32
		local function getStarts() return starts end
		---@export "C" shared_test_same fn(x: u64): u64
		local function same(x) return x end
		---@export "C" shared_test_greet fn(name: string): string
		local function greet(name) return "hello " .. name end
		---@export "C" shared_test_call fn(callback: ptr, x: i32): i32
		local function call(callback, x)
			local offset = 7
			return require("ffi").cast("int32_t (*)(int32_t)", callback)(x) + offset
		end
		---@export "C" shared_test_ten fn(x: i32): i32
		local function ten(x) return x * 10 end
	]])
	const library = ffi.load(place)
	ffi.cdef([[
		uint32_t shared_test_add(uint32_t a, uint32_t b);
		int32_t shared_test_starts(void);
		uint64_t shared_test_same(uint64_t x);
		const char *shared_test_greet(const char *name);
		int32_t shared_test_call(void *callback, int32_t x);
		int32_t shared_test_ten(int32_t x);
	]])
	test.equal(library.shared_test_add(4294967295, 2), 1)
	test.equal(library.shared_test_starts(), 1)
	test.truthy(library.shared_test_same(18446744073709551557ULL) == 18446744073709551557ULL)
	test.equal(ffi.string(library.shared_test_greet("you")), "hello you")
	test.equal(library.shared_test_call(ffi.cast("void *", library.shared_test_ten), 4), 47, "a call inside of a call")
end)

test.it("a shared library of Teal, and one without exports", function()
	const place = loadShared("typed", '---@export "C" shared_test_teal fn(a: i32): i32\nlocal function add(a: integer): integer return a + 1 end', "init.tl")
	ffi.cdef("int32_t shared_test_teal(int32_t a);")
	test.equal(ffi.load(place).shared_test_teal(1), 2)
	const isDone, err = pcall(loadShared, "empty", "return {}")
	test.falsy(isDone)
	test.includes(errors.message(err), "no `---@export")
end)

test.it("an error in a shared library ends the process that called it", function()
	const place = loadShared("panicking", '---@export "C" shared_test_fail fn(): i32\nlocal function fail() error("on purpose") end')
	const host = path.join(env.tmpdir(), "host.lua")
	fs.write(host, "local ffi = require('ffi') ffi.cdef('int32_t shared_test_fail(void);') ffi.load(...).shared_test_fail() print('returned')")
	const code, output, err = process.exec(assert(env.execPath()), { "--lua", host, place })
	test.notEqual(code, 0)
	test.falsy((output or ""):find("returned", 1, true))
	test.includes(err or "", "lde: panic in exported function 'shared_test_fail'")
	test.includes(err or "", "on purpose")
end)

const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const json = require("lde-core.base.json")
const packages = require("lde-core.package")
const runPackage = require("lde-core.run.package")
const runtime = require("lde-core.run.runtime")
const script = require("lde-core.run.script")
const verbosity = require("lde-core.base.verbosity")
const project = require("tests.lib.project")

test.it("each program has globals and C declarations of its own", function()
	const source = "leaked = (leaked or 0) + 1; require('ffi').cdef('typedef struct { int a; } own_t;'); return leaked"
	for _ = 1, 2 do test.deepEqual({ runtime.executeString(source) }, { true, 1 }) end
end)

test.it("a program knows its file, and a failure says where it was", function()
	const dir = project.write("programs", { ["ok.lua"] = "return arg[0], arg[1]", ["bad.lua"] = "local text = 'broken'\nerror(text)" })
	const file = path.join(dir, "ok.lua")
	test.deepEqual({ runtime.executeFile(file, { args = { "one" } }) }, { true, file })
	const isDone, err = runtime.executeFile("bad.lua", { cwd = dir })
	test.falsy(isDone)
	test.includes(tostring(err), ":2: broken")
	test.falsy(runtime.executeFile(path.join(dir, "missing.lua")))
end)

test.it("the working directory and environment are restored, also after an error", function()
	const before = env.cwd()
	for _, code in ipairs({ "return require('env').var('LDE_TEST_OWN')", "error('x')" }) do
		runtime.executeString(code, { cwd = project.write("elsewhere", { ["a"] = "" }), env = { LDE_TEST_OWN = "1" } })
		test.equal(env.cwd(), before)
		test.equal(env.var("LDE_TEST_OWN"), nil)
	end
end)

test.it("the lua command line: code before a file, all in one state", function()
	const dir = project.write("cli", { ["show.lua"] = "return value .. table.concat(arg, ',') .. select('#', ...)" })
	const file = path.join(dir, "show.lua")
	test.deepEqual({ runtime.executeLuaCLI({ "-e", "value = 'x'", file, "a", "b" }) }, { true, "xa,b2" })
	test.deepEqual({ runtime.executeLuaCLI({ "-e", "a = 1", "-e", "return a + 1" }) }, { true, 2 })
	for _, args in ipairs({ {}, { "-e" }, { path.join(dir, "missing.lua") } }) do
		const isDone, err = runtime.executeLuaCLI(args)
		test.falsy(isDone)
		test.truthy(err)
	end
end)

test.it("a package runs its bin, else its init.lua, in its own directory", function()
	const show = "return ... or require('env').cwd()"
	const files = { ["target/app/init.lua"] = "return 'init'", ["target/app/cli.lua"] = "return 'cli'", ["src/own.lua"] = "return 'own'" }
	const package, dir = project.create("app", {}, files)
	test.deepEqual({ runPackage.file(package) }, { true, "init" })
	test.deepEqual({ runPackage.file(package, "src/own.lua") }, { true, "own" })
	test.deepEqual({ runPackage.string(package, "return io.open('lde.json') ~= nil") }, { true, true })
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "app", version = "0.1.0", bin = "cli.lua" }))
	test.deepEqual({ runPackage.file(assert(packages.open(dir))) }, { true, "cli" }, show)

	const library = project.create("library")
	const isDone, err = runPackage.file(library)
	test.falsy(isDone)
	test.includes(tostring(err), "no runnable entry point")
end)

test.it("a program without an extension may be Lua or something else", function()
	if jit.os == "Windows" then return end
	const package, dir = project.create("tools", {}, {
		["tool"] = "#!/usr/bin/env lua\nreturn 'lua'", ["shell"] = "#!" .. require("lde-core.native.shell").getShellPath() .. "\nexit 3\n",
	})
	fs.chmod(path.join(dir, "shell"), 0x1ed)
	test.deepEqual({ runPackage.file(package, path.join(dir, "tool")) }, { true, "lua" })
	const isDone, err = runPackage.file(package, path.join(dir, "shell"))
	test.falsy(isDone)
	test.includes(tostring(err), "exit code 3")
end)

test.it("a script gets its arguments as they are", function()
	const package = project.create("scripted", { scripts = { say = "echo", fail = "exit 3" } })
	const isDone, output = script.run(package, "say", true, { "a  b", "it's", "$HOME" })
	test.truthy(isDone)
	if jit.os ~= "Windows" then test.includes(output or "", "a  b it's $HOME") end
	test.falsy(script.run(package, "fail", true))
	test.falsy(pcall(script.run, package, "missing", true))
end)

test.it("profiles a program, and tells what was asked for in files", function()
	const dir = project.write("profiled", { ["work.lua"] = [[
		kept = {}
		for i = 1, 2000 do kept[i] = ("x"):rep(1024) .. i end
		local function work() local sum = 0 for i = 1, 1000000 do sum = sum + i % 7 end return sum end
		for _ = 1, 100 do work() end
	]] })
	const files = { json = path.join(dir, "p.json"), flamegraph = path.join(dir, "p.html"), memoryGraph = path.join(dir, "m.html") }
	local isDone = false
	verbosity.quietly(function()
		isDone = runtime.executeFile(path.join(dir, "work.lua"), {
			profiling = { cpu = true, memory = true, json = files.json, flamegraph = files.flamegraph, memoryGraph = files.memoryGraph },
		})
	end)
	test.truthy(isDone)
	const profile = assert(json.decode(assert(fs.read(files.json)))) --[[@as { total: number, memory: { retained: number } }]]
	test.greater(profile.total, 0)
	test.greater(profile.memory.retained, 2000 * 1024)
	for _, file in ipairs({ files.flamegraph, files.memoryGraph }) do
		test.includes(assert(fs.read(file)), "</html>")
	end
	test.falsy(runtime.executeString("this is no Lua", { profiling = { cpu = true } }))
end)

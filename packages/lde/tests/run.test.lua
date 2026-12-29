const test = require("lde-test")
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const cli = require("tests.lib.ldecli")
const json = require("lde-core.base.json")
const project = require("tests.lib.project")

const LOOP = "local function work() local sum = 0 for i = 1, 3000000 do sum = sum + i % 7 end return sum end for _ = 1, 30 do work() end"

test.it("a tool finds the modules of the package it is used in, and the Lua to start others with", function()
	const user = project.create("tool-user", {}, { ["target/theirs.lua"] = "return 'theirs'", ["target/shared.lua"] = "return 'not this'" })
	-- cmd.exe takes the first and the last quote of a line away.
	const quote = jit.os == "Windows" and '"' or ""
	const tool = project.create("some-tool", {}, {
		["src/init.lua"] = "print(require('theirs'), require('shared')) io.stdout:flush() os.execute('" .. quote .. "\"' .. arg[-1] .. '\" -e \"print(jit ~= nil, require([[theirs]]))\"" .. quote .. "')",
		["target/shared.lua"] = "return 'shared'",
	})
	test.equal((cli({ "x", "--path", tool }, user).stdout:gsub("\r", "")), "theirs\tshared\ntrue\ttheirs\n")
end)

test.it("runs the package, a file of it or a script, and hands over the arguments", function()
	-- No `echo`: that of cmd.exe also prints the quotes around an argument.
	const program = '"' .. assert(env.execPath()):gsub("\\", "/") .. '"'
	const dir = project.create("runs", { scripts = { say = program .. " own.lua said" } }, {
		["src/init.lua"] = "print('main', ...)", ["own.lua"] = "print('own', arg[0]:match('[^/\\\\]+$'), ...)",
	})
	const cases = {
		[{ "run", "--", "--a", "b" }] = "main\t--a\tb\n", [{ "run", "own.lua", "--", "x" }] = "own\town.lua\tx\n",
		[{ "own.lua", "x" }] = "own\town.lua\tx\n", [{ "say" }] = "own\town.lua\tsaid\n",
		[{ "run", "say", "--", "x y" }] = "own\town.lua\tsaid\tx y\n",
	}
	for args, expected in pairs(cases) do
		const result = cli(args, dir)
		test.equal(result.stdout, expected, result.stderr)
	end
end)

test.it("ends like the program, and fails if there is none", function()
	const dir = project.create("exits", {}, { ["src/init.lua"] = "os.exit(3)" })
	test.equal(process.exec(assert(env.execPath()), { "run" }, { cwd = dir }), 3)
	const result = cli({ "run", "nothing" }, dir)
	test.falsy(result.isDone)
	test.includes(result.output, "nothing")
end)

test.it("shows where an error is, in the file the user wrote", function()
	const name = ("long"):rep(16) -- Lua shortens the names of such files.
	const dir = project.create(name, {}, {
		["src/init.lua"] = "local x = 2\n\nfoo()\n\nlocal i = 1", ["loose.lua"] = "local a = 1\nlocal b = ",
		["src/broken.lua"] = "local = 1", ["asks.lua"] = "require('" .. name .. ".broken')",
	})
	const result = cli({ "run" }, dir)
	test.includes(result.stderr, "3 │ foo()\n  │ ^^^\n4 │ \n5 │ local i = 1")
	test.includes(result.stderr, path.join("src", "init.lua:3"))
	test.falsy(result.stderr:find("traceback", 1, true))
	const syntax = cli({ "loose.lua" }, dir).stderr
	test.includes(syntax, "2 │ local b = ")
	test.equal(syntax:find("[string", 1, true), nil)
	const module = cli({ "asks.lua" }, dir).stderr
	test.includes(module, path.join("src", "broken.lua:1"))
end)

test.it("runs Teal, and shows its errors", function()
	const dir = project.create("teal", {}, { ["src/init.tl"] = "local x: number = 4\nprint(x)" })
	fs.delete(path.join(dir, "src", "init.lua"))
	const output = cli({ "run" }, dir).output
	test.equal(output, "4\n")
	fs.write(path.join(dir, "loose.tl"), "print('loose')\nlocal x: = 1")
	const result = cli({ "loose.tl" }, dir)
	test.falsy(result.isDone)
	test.includes(result.stderr, "loose.tl:2:")
end)

test.it("profiles a program", function()
	const dir = project.create("profiled", {}, { ["src/init.lua"] = LOOP })
	const result = cli({ "run", "--profile", "--json", "--memprof", "--flamegraph", "own.html" }, dir)
	test.truthy(result.isDone, result.output)
	test.includes(result.output, "work")
	const profile = assert(json.read(path.join(dir, "profile.json")))
	test.greater(profile.total --[[@as number]], 0)
	test.truthy(profile.memory)
	test.truthy(fs.exists(path.join(dir, "own.html")))
	test.falsy(cli({ "run", "--profile", "--watch" }, dir).isDone)
end)

test.it("--jit says what could not be compiled", function()
	const dir = project.create("aborting", {}, {
		["src/init.lua"] = "for i = 1, 300 do local f = function() return i end f() end", ["fine.lua"] = LOOP,
	})
	const output = cli({ "run", "--jit" }, dir).output
	test.includes(output, "aborted at " .. path.join("src", "init.lua:1"))
	const fine = cli({ "run", "--jit", "fine.lua" }, dir).output
	test.includes(fine, "0 aborted")
end)

test.it("a deleted directory is an error like others", function()
	if jit.os == "Windows" then return end
	const dir = project.write("deleted", { ["a"] = "" })
	const code, _, err = process.exec("sh", { "-c", 'rm -r "$1"; exec "$2" run', "sh", dir, assert(env.execPath()) }, { cwd = dir })
	test.notEqual(code, 0)
	test.includes(err or "", "no longer exists")
end)

test.it("a program that ends itself with error() has said everything", function()
	const dir = project.write("silent", { ["quiet.lua"] = "error()", ["blank.lua"] = "error('')", ["object.lua"] = "error({})" })
	const quiet = cli({ "quiet.lua" }, dir)
	test.equal(quiet.output, "")
	test.falsy(quiet.isDone)
	test.includes(cli({ "blank.lua" }, dir).output, "gave no reason")
	test.includes(cli({ "object.lua" }, dir).output, "a table value")
end)

test.it("an error which was raised again shows where it comes from", function()
	const locate = require("lde.util.error-location")
	const dir = project.write("raised-again", { ["src/again.lua"] = "one\ntwo\nthree\nfour\nfive\n" })
	const place = path.join("src", "again.lua")
	const found = locate(place .. ":5: " .. place .. ":3: broken: at x:9: y", { dir = dir })
	test.equal(found?.line, 3)
	test.equal(found?.message, "broken: at x:9: y")
	test.equal(found?.lines and found.lines[3], "three")
	test.equal(locate(place .. ":4: broken", { dir = dir })?.line, 4)
end)

test.it("the profile is there if the program ends itself, and so is its exit code", function()
	const dir = project.create("leaves", {}, { ["src/init.lua"] = LOOP .. " pcall(function() os.exit(3) end) print('still here')" })
	const code, stdout, err = process.exec(assert(env.execPath()), { "run", "--profile", "--json" }, { cwd = dir })
	test.equal(code, 3, err)
	test.falsy((stdout or ""):find("still here", 1, true))
	test.truthy(project.read(dir, "profile.json").total)
end)

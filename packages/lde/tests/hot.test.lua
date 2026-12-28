const test = require("lde-test")
const env = require("env")
const fs = require("fs")
const json = require("lde-core.base.json")
const path = require("path")
const process = require("process")
const project = require("tests.lib.project")
const session = require("tests.lib.session")
const sleep = require("util.system").sleep

--- Appends to log.txt what `main` makes of the module `part`, and how often it ran in this Lua state.
const MAIN = [[
	runs = (runs or 0) + 1
	local log = assert(io.open("log.txt", "a"))
	log:write(require("%s.part"), " run ", runs, "\n")
	log:close()
]]

--- A change of a file as one step: an empty file in between would be a change as well.
---@param file string
---@param content string
local function replace(file, content)
	fs.write(file .. ".new", content)
	-- Windows moves nothing over a file which somebody reads right now.
	for _ = 1, 100 do
		if fs.move(file .. ".new", file) then return end
		sleep(10)
	end
	error("cannot replace " .. file)
end

---@param name string
---@param files table<string, string>?
---@return string dir
---@return string log
local function create(name, files)
	const all = { ["src/init.lua"] = MAIN:format(name), ["src/part.lua"] = "return 'one'" }
	for file, content in pairs(files or {}) do all[file] = content end
	const dir = project.create(name, {}, all)
	return dir, path.join(dir, "log.txt")
end

test.it("--hot keeps the state and loads only what changed", function()
	const dir, log = create("hot")
	const output = session({ "run", "--hot" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "part.lua"), "return 'two'")
		waitFor(log, "two run 2")
	end)
	test.includes(output, "Reloaded hot.part")
end)

test.it("--watch starts with a new state", function()
	const dir, log = create("watched")
	session({ "run", "--watch" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "part.lua"), "return 'two'")
		waitFor(log, "two run 1")
	end)
end)

--- Writes a line, and goes on until there is a file called stop. Not forever, should a test fail.
const ENDLESS = [[
	local function write(text) local log = assert(io.open("log.txt", "a")) log:write(text, "\n") log:close() end
	write(require("%s.part") .. " with " .. tostring((...)))
	local deadline = os.time() + 30
	while os.time() < deadline do
		local stop = io.open("stop")
		if stop then stop:close() break end
	end
	write("ended")
]]

test.it("--watch restarts a program which does not end, also one of a script", function()
	const dir, log = create("endless", { ["src/init.lua"] = ENDLESS:format("endless") })
	const config = assert(json.read(path.join(dir, "lde.json")))
	config.scripts = { serve = '"' .. assert(env.execPath()) .. '" run -- script' }
	fs.write(path.join(dir, "lde.json"), json.encode(config))
	for word, args in pairs({ word = { "run", "--watch", "--", "word" }, script = { "run", "--watch", "serve" } }) do
		fs.delete(log)
		fs.delete(path.join(dir, "stop"))
		replace(path.join(dir, "src", "part.lua"), "return 'one'")
		session(args, dir, function(waitFor)
			waitFor(log, "one with " .. word)
			replace(path.join(dir, "src", "part.lua"), "return 'two'")
			waitFor(log, "two with " .. word)
			fs.write(path.join(dir, "stop"), "")
			waitFor(log, "ended")
		end)
		const expected = ("one with %s\ntwo with %s\nended\n"):format(word, word)
		test.equal((assert(fs.read(log)):gsub("\r", "")), expected, "the first one was stopped")
	end
end)

test.it("a program ends together with the lde which watches it", function()
	const dir, log = create("orphan", { ["src/init.lua"] = ENDLESS:format("orphan") })
	const child = assert(process.spawn(assert(env.execPath()), { "run", "--watch" }, { cwd = dir }))
	for _ = 1, 1000 do
		if fs.exists(log) then break end
		sleep(10)
	end
	child:kill()
	child:wait()
	sleep(200)
	fs.write(path.join(dir, "stop"), "")
	sleep(300)
	test.equal((assert(fs.read(log)):gsub("\r", "")), "one with nil\n", "nobody was there to see that it may stop")
end)

test.it("--hot leaves a loop which polls, with the JIT compiler on", function()
	const dir, log = create("loop", { ["src/init.lua"] = MAIN:format("loop") .. [[
		assert(jit.status() and not debug.gethook())
		local isLogged
		package.hot.accept(function(name)
			local log = assert(io.open("log.txt", "a")) log:write("accepted ", name, "\n") log:close()
		end)
		while true do package.hot.poll() end
	]] })
	session({ "run", "--hot" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "part.lua"), "return 'two'")
		waitFor(log, "accepted loop.part")
		waitFor(log, "two run 2")
	end)
end)

test.it("--hot goes on after an error in the program, with a new state", function()
	const dir, log = create("failing")
	const output = session({ "run", "--hot" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "init.lua"), MAIN:format("failing") .. "error('broken')")
		waitFor(log, "one run 2")
		replace(path.join(dir, "src", "init.lua"), MAIN:format("failing") .. "--")
		waitFor(log, "one run 1\none run 2\none run 1")
	end)
	test.includes(output, "broken")
	test.includes(output, path.join("src", "init.lua:5"))
end)

test.it("--hot compiles Teal again", function()
	const dir, log = create("typed", {
		["src/word.tl"] = "local word: string = 'one'\nreturn word", ["src/part.lua"] = "return require('typed.word')",
	})
	session({ "run", "--hot" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "word.tl"), "local word: string = 'two'\nreturn word")
		waitFor(log, "two run 2")
	end)
end)

test.it("--hot keeps the program while the build is broken", function()
	const dir, log = create("refusing", { ["build.lua"] = [[
		local build = require("lde-build")
		local part = build:read("part.lua")
		build:write(build.cacheDir .. "/seen.txt", part)
		if part:find("bad") then error("a bad word") end
	]] })
	const output = session({ "run", "--hot" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "part.lua"), "return 'bad'")
		waitFor(path.join(dir, "target", ".lde-cache", "refusing", "seen.txt"), "bad")
		replace(path.join(dir, "src", "part.lua"), "return 'three'")
		waitFor(log, "three run 2")
	end)
	test.includes(output, "The reload failed")
	test.includes(output, "a bad word")
	test.falsy((fs.read(log) or ""):find("bad run", 1, true))
end)

const LOOSE = "local log = assert(io.open('log.txt', 'a')) log:write('%s\\n') log:close() %s"

test.it("a program does not start itself again by what it writes", function()
	const dir = project.write("writing", { ["main.lua"] = LOOSE:format("one", "error('broken')") })
	const log = path.join(dir, "log.txt")
	for _, mode in ipairs({ "--hot", "--watch" }) do
		fs.delete(log)
		replace(path.join(dir, "main.lua"), LOOSE:format("one", "error('broken')"))
		session({ "main.lua", mode }, dir, function(waitFor)
			waitFor(log, "one")
			sleep(300)
			replace(path.join(dir, "main.lua"), LOOSE:format("two", ""))
			waitFor(log, "two")
		end)
		test.equal((assert(fs.read(log)):gsub("\r", "")), "one\ntwo\n", mode)
	end
end)

test.it("--hot and --watch run a file outside of a package", function()
	const dir = project.write("loose", { ["main.lua"] = LOOSE:format("one", "") })
	session({ "main.lua", "--hot" }, dir, function(waitFor)
		waitFor(path.join(dir, "log.txt"), "one")
		replace(path.join(dir, "main.lua"), LOOSE:format("two", ""))
		waitFor(path.join(dir, "log.txt"), "two")
	end)
end)

test.it("lde test --watch runs the tests again", function()
	const line = "require('lde-test').it('x', function() io.open('log.txt', 'a'):write('%s\\n'):close() end)"
	const dir, log = create("tested", { ["tests/a.test.lua"] = line:format("one") })
	session({ "test", "--watch" }, dir, function(waitFor)
		waitFor(log, "one")
		replace(path.join(dir, "tests", "a.test.lua"), line:format("two"))
		waitFor(log, "two")
	end)
end)

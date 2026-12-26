const test = require("lde-test")
const fs = require("fs")
const path = require("path")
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
		local file = assert(io.open("src/part.lua")) local part = file:read("*a") file:close()
		require("lde-build"):write("part.lua", part)
		require("lde-build"):write("init.lua", assert(io.open("src/init.lua")):read("*a"))
		if part:find("bad") then
			local log = assert(io.open("log.txt", "a")) log:write("refused\n") log:close()
			error("a bad word")
		end
	]] })
	const output = session({ "run", "--hot" }, dir, function(waitFor)
		waitFor(log, "one run 1")
		replace(path.join(dir, "src", "part.lua"), "return 'bad'")
		waitFor(log, "refused")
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

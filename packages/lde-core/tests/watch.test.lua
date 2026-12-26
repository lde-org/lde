const test = require("lde-test")
const path = require("path")
const guest = require("lde-core.watch.guest")
const runtime = require("lde-core.run.runtime")
const project = require("tests.lib.project")

--- A state with modules: main needs b and c, and b needs a.
---@param isHot boolean
---@return lua.State
---@return lde.watch.Guest guest
---@return string dir
local function open(isHot)
	const dir = project.write("modules", {
		["a.lua"] = "return 'a'", ["b.lua"] = "return 'b' .. require('a')", ["c.lua"] = "return 'c'",
		["main.lua"] = "return require('b') .. require('c')",
		["listening.lua"] = "package.hot.accept(function(name) table.insert(seen, name) end)",
	})
	const state = runtime.createState({ packagePath = path.join(dir, "?.lua") })
	state:eval("seen = {}")
	const functions = state:load(string.dump(guest), "@guest"):eval({
		isHot = isHot, entryKey = "entry", exitMarker = "EXIT", toKey = path.basename, poll = || -> false,
	}) --[[@as lua.Table]]
	const names = { "knows", "reload", "notify", "beginEntry" }
	const found = {} ---@type table<string, unknown>
	for _, name in ipairs(names) do found[name] = functions:get(name) end
	return state, found --[[@as lde.watch.Guest]], dir
end

test.it("a change drops the module and everything that needs it", function()
	const state, program = open(true)
	test.equal(state:eval("require('main')"), "bac")
	const knows, reload = program.knows, program.reload
	test.truthy(knows("a.lua"))
	test.falsy(knows("unknown.lua"))
	test.equal(reload("a.lua"), "a, b, main")
	test.equal(state:eval("package.loaded.c"), "c")
	test.equal(state:eval("package.loaded.b"), nil)
	test.equal(reload("a.lua"), nil, "it is not loaded any more")
	state:close()
end)

test.it("callbacks hear of each reload once, a module also of its own", function()
	const state, program = open(true)
	state:eval("require('listening') require('main')")
	const reload, notify = program.reload, program.notify
	reload("listening.lua")
	reload("c.lua")
	notify()
	notify()
	test.equal(state:eval("table.concat(seen, ' ')"), "listening c main")
	state:close()
end)

test.it("a callback of the program itself is only there until it runs again", function()
	const state, program = open(true)
	state:load("require('c') package.hot.accept(function() table.insert(seen, 'called') end)", "@entry"):eval()
	program.beginEntry()
	program.reload("c.lua")
	program.notify()
	test.equal(state:eval("#seen"), 0)
	test.falsy(state:load("package.hot.accept(1)"):pcall())
	state:close()
end)

test.it("os.exit ends the program and not lde, and --watch has no package.hot", function()
	const state = open(false)
	const _, err = state:load("os.exit(3)"):pcall()
	test.includes(tostring(err), "EXIT3")
	test.equal(state:eval("package.hot"), nil)
	state:close()
end)

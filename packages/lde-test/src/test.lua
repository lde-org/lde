--- What makes `require("lde-test")` work in a Lua state, and runs its tests from outside.
const makeAssertions = require("lde-test.assertions")
const makeSuite = require("lde-test.suite")

--- What is used of a `lua.State`, as this package knows nothing about lua-sys.
---@interface lde.test.State
---@field load fun(self: lde.test.State, code: string, name: string): { eval: fun(self: unknown, ...: unknown): unknown }

--- Told what happens while the tests of a file run.
---@class lde.test.Reporter
---@field onStart fun()
---@field onEnd fun(name: string, err: string?)
---@field onSkip fun(name: string)

---@param state lde.test.State
---@param reporter lde.test.Reporter
---@return fun() run # To call after the test file was run.
local function setup(state, reporter)
	const assertions = state:load(string.dump(makeAssertions), "@lde-test"):eval()
	-- Nothing may be returned to the state of the tests.
	return state:load(string.dump(makeSuite), "@lde-test"):eval(
		assertions,
		function() reporter.onStart() end,
		---@param name string
		---@param err string?
		function(name, err) reporter.onEnd(name, err) end,
		---@param name string
		function(name) reporter.onSkip(name) end
	) --[[@as fun()]]
end

return { setup = setup }

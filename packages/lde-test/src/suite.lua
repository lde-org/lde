--- Collects the tests of a file and runs them: `test.it`, `test.afterEach` and so on. Their types are in init.lua.
---
--- It runs in the Lua state of the tests, to which it is handed as bytecode: it may only use globals and what is
--- inside the function.

---@class lde.test.Case
---@field name string
---@field run fun()? # Nothing for a test which is skipped.

---@param assertions table<string, function>
---@param onStart fun()
---@param onEnd fun(name: string, err: string?)
---@param onSkip fun(name: string)
---@return fun() run
return function(assertions, onStart, onEnd, onSkip)
	const cases = {} ---@type lde.test.Case[]
	const afterEach, afterAll = {}, {} ---@type (fun())[], (fun())[]
	const suite = assertions

	---@param name string
	---@param run fun()?
	local function add(name, run)
		if type(name) ~= "string" then error("a test needs a name, and this is " .. type(name), 3) end
		cases[#cases + 1] = { name = name, run = run }
	end

	---@param name string
	---@param run fun()
	function suite.it(name, run) add(name, run) end

	---@param name string
	function suite.skip(name) add(name) end

	---@param condition unknown
	function suite.skipIf(condition) return condition and suite.skip or suite.it end

	---@param condition unknown
	function suite.skipUnless(condition) return condition and suite.it or suite.skip end

	---@param run fun()
	function suite.afterEach(run) afterEach[#afterEach + 1] = run end

	---@param run fun()
	function suite.afterAll(run) afterAll[#afterAll + 1] = run end

	-- Before lde had its name, this was called lpm-test.
	const loadSuite = || -> suite
	package.preload["lde-test"], package.preload["lpm-test"] = loadSuite, loadSuite

	--- An error of any type, as only a string gets out of this Lua state.
	---@param run fun()
	---@return string?
	local function try(run)
		const isDone, err = pcall(run)
		return not isDone and tostring(err) or nil
	end

	return function()
		for _, case in ipairs(cases) do
			if case.run then
				onStart()
				local err = try(case.run)
				for _, run in ipairs(afterEach) do err = try(run) or err end
				onEnd(case.name, err)
			else
				onSkip(case.name)
			end
		end
		for index, run in ipairs(afterAll) do
			const err = try(run)
			if err then onEnd("afterAll #" .. index, err) end
		end
	end
end

--- The backend `make`.
const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")
const getMake = require("lde-core.native.make")

---@param rockContext lde.build.RockContext
---@param make string
---@param target string
---@param ... table<string, string>? # Variables. Later ones win.
---@return string? err
local function runMake(rockContext, make, target, ...)
	-- LuaRocks gives it the compiler in any case.
	const assigned = { CC = rockContext.variables.CC or "cc" } ---@type table<string, string>
	for index = 1, select("#", ...) do
		for name, value in pairs((select(index, ...)) or {}) do assigned[name] = context.expand(value, rockContext.variables) end
	end
	const args = {} ---@type string[]
	const makefile = rockContext.build.makefile
	if makefile then
		args[1] = "-f"
		args[2] = makefile
	end
	-- There may be several.
	for word in target:gmatch("%S+") do args[#args + 1] = word end
	for name, value in pairs(assigned) do args[#args + 1] = name .. "=" .. value end

	-- A variable on the command line wins over what the makefile does with it, even `+=`. So the ones which the
	-- rockspec does not name are only in the environment.
	return execute(rockContext, make, args, context.getBuildEnvironment(rockContext))
end

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		const build, make = rockContext.build, getMake()
		if build.build_pass ~= false then
			const err = runMake(rockContext, make, build.build_target or "", build.build_variables, build.variables)
			if err then return nil, "make failed: " .. err end
		end
		if build.install_pass ~= false then
			const err = runMake(rockContext, make, build.install_target or "install", build.install_variables, build.variables)
			if err then return nil, "make install failed: " .. err end
		end
		return true
	end,
}

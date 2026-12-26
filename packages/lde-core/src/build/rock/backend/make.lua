--- The backend `make`.
const process = require("process")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")
const mingw = require("lde-core.native.mingw")
const toolchain = require("lde-core.native.toolchain")

---@param rockContext lde.build.RockContext
---@param target string
---@param ... table<string, string>? # Variables. Later ones win.
---@return string? err
local function runMake(rockContext, target, ...)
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
	return execute(rockContext.dir, toolchain.getMakeBin(), args, context.getBuildEnvironment(rockContext))
end

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		mingw.ensureMingw()
		const build = rockContext.build
		if process.exec(toolchain.getMakeBin(), { "--version" }) ~= 0 then
			return nil, "Package '" .. (rockContext.rock.spec.package or "?") .. "' requires 'make' to build, but it was "
				.. "not found. Install make (e.g. build-essential on Debian/Ubuntu, Xcode Command Line Tools on macOS)."
		end

		if build.build_pass ~= false then
			const err = runMake(rockContext, build.build_target or "", build.build_variables, build.variables)
			if err then return nil, "make failed: " .. err end
		end
		if build.install_pass ~= false then
			const err = runMake(rockContext, build.install_target or "install", build.install_variables, build.variables)
			if err then return nil, "make install failed: " .. err end
		end
		return true
	end,
}

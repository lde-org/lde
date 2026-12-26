--- The backend `make`.
const path = require("path")
const process = require("process")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")
const files = require("lde-core.build.rock.files")
const mingw = require("lde-core.native.mingw")
const toolchain = require("lde-core.native.toolchain")

---@param rockContext lde.build.RockContext
---@param make string
---@param target string
---@param ... table<string, string>? # Variables. Later ones win.
---@return string? err
local function runMake(rockContext, make, target, ...)
	const assigned = {} ---@type table<string, string>
	for index = 1, select("#", ...) do
		for name, value in pairs((select(index, ...)) or {}) do assigned[name] = value end
	end
	const args = {} ---@type string[]
	for name, value in pairs(assigned) do
		args[#args + 1] = name .. "=" .. context.expand(value, rockContext.variables)
	end
	const makefile = rockContext.build.makefile
	if makefile then
		args[#args + 1] = "-f"
		args[#args + 1] = makefile
	end
	if target ~= "" then args[#args + 1] = target end

	-- A variable on the command line wins over what the makefile does with it, even `+=`. So the ones which the
	-- rockspec does not name are only in the environment.
	const variables = context.getEnvironment()
	for name, value in pairs(rockContext.variables) do variables[name] = value end
	return execute(rockContext.dir, make, args, variables)
end

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		mingw.ensureMingw()
		const make, build = toolchain.getMakeBin(), rockContext.build
		if process.exec(make, { "--version" }) ~= 0 then
			return nil, "Package '" .. (rockContext.rock.spec.package or "?") .. "' requires 'make' to build, but it was "
				.. "not found. Install make (e.g. build-essential on Debian/Ubuntu, Xcode Command Line Tools on macOS)."
		end

		local err = runMake(rockContext, make, build.build_target or "", build.variables)
		if err then return nil, "make failed: " .. err end
		err = runMake(rockContext, make, build.install_target or "install", build.variables, build.install_variables)
		if err then return nil, "make install failed: " .. err end

		files.copyPrograms(path.join(rockContext.modulesDir, "bin"), rockContext.outputDir)
		return true
	end,
}

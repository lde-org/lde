--- Any other backend is a module that a rock brings: `luarocks.build.<type>` of the rock `luarocks-build-<type>`,
--- which is in `build_dependencies`.
const path = require("path")
const rocked = require("rocked")

const environment = require("lde-core.build.environment")

---@param dir string
---@param ... string
---@return string
local function getSearchPath(dir, ...)
	const places = {} ---@type string[]
	for index, place in ipairs({ ... }) do places[index] = path.join(dir, place) end
	return table.concat(places, ";")
end

---@type lde.build.RockBackend
return {
	---@param context lde.build.RockContext
	run = function(context)
		const spec, modulesDir = context.rock.spec, context.modulesDir
		local reason ---@type string?
		const isDone, result = environment.run({}, context.dir, function()
			const isBuilt, err = rocked.runBackend(context.rock.buildType, {
				name = spec.package,
				version = spec.version,
				build = spec.build,
				variables = context.variables,
			}, {
				cwd = context.dir,
				libDir = modulesDir,
				packagePath = getSearchPath(modulesDir, "?.lua", path.join("?", "init.lua")),
				cpath = getSearchPath(modulesDir, "?.so", "?.dll", "?.dylib"),
			})
			reason = err
			return isBuilt
		end)
		if not isDone then return nil, "Build error: " .. tostring(result) end
		if not result then return nil, "Build error: " .. (reason or "unknown error") end
		return true
	end,
}

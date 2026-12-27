--- Any other backend is a module that a rock brings: `luarocks.build.<type>` of the rock `luarocks-build-<type>`,
--- which is in `build_dependencies`. It has all of Lua, so it runs in a process of its own, `lde __rock-backend`.
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")

const applyPlatforms = require("lde-core.package.rock.platforms")
const environment = require("lde-core.build.environment")
const execute = require("lde-core.build.rock.execute")
const getEnvironment = require("lde-core.build.rock.context").getEnvironment
const json = require("lde-core.base.json")

---@class lde.build.BackendRequest
---@field type string
---@field text string # Of the rockspec.
---@field variables table<string, string>
---@field dir string
---@field modulesDir string

---@param dir string
---@param ... string
---@return string
local function getSearchPath(dir, ...)
	const places = {} ---@type string[]
	for index, place in ipairs({ ... }) do places[index] = path.join(dir, place) end
	return table.concat(places, ";")
end

---@param request lde.build.BackendRequest
---@return boolean? isDone
---@return string? err
local function run(request)
	const isRead, spec = rocked.parse(request.text)
	if not isRead or type(spec) ~= "table" then return nil, tostring(spec) end
	applyPlatforms(spec)
	-- What LuaRocks adds when it reads one.
	const rockspec = { name = spec.package, variables = request.variables } ---@type table<string, unknown>
	for name, value in pairs(spec --[[@as unknown]] --[[@as table<string, unknown>]]) do rockspec[name] = value end
	return rocked.runBackend(request.type, rockspec, {
		cwd = request.dir,
		libDir = request.variables.LIBDIR,
		packagePath = getSearchPath(request.modulesDir, "?.lua", path.join("?", "init.lua")),
		cpath = getSearchPath(request.modulesDir, "?.so", "?.dll", "?.dylib"),
	})
end

---@type lde.build.RockBackend
const custom = {
	---@param context lde.build.RockContext
	run = function(context)
		const request = {
			type = context.rock.buildType, text = context.rock.text, variables = context.variables, dir = context.dir, modulesDir = context.modulesDir,
		} ---@type lde.build.BackendRequest
		const launcher = context.launcher
		const executable = launcher.executable
		if executable then
			const file = path.join(launcher:getTemporaryDir(), "request.json")
			assert(fs.write(file, json.encode(request)))
			-- Those for Rust and Go get what they need themselves.
			const err = execute(context, executable, { "__rock-backend", file }, getEnvironment(context), { usesNetwork = true })
			return err == nil, err and "Build error: " .. err
		end

		launcher:prepare({ actions = { "sh", "net" }, variables = {} })
		local reason ---@type string?
		const isDone, result = environment.run(getEnvironment(context), context.dir, function()
			const isBuilt, err = run(request)
			reason = err
			return isBuilt == true
		end)
		if not isDone then return nil, "Build error: " .. tostring(result) end
		if not result then return nil, "Build error: " .. (reason or "unknown error") end
		return true
	end,
}

--- The process for it.
---@param file string
function custom.main(file)
	const request = json.read(file) --[[@as unknown]] --[[@as lde.build.BackendRequest?]]
	if not request then error("lde __rock-backend needs a request", 0) end
	const isDone, err = run(request)
	if isDone then return end
	io.stderr:write(err or "unknown error", "\n")
	os.exit(1)
end

return custom

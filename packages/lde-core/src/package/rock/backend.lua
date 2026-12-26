--- Which build backends cannot do without LuaRocks: they look into what it has installed, and call its own builds.
--- For the others, a few functions are enough, which `rocked` has.
const NEEDS_LUAROCKS = { hooks = true } ---@type table<string, true>

--- LuaRocks is a rock too. The backend is only a module of it.
---@param dependencies table<string, lde.Dependency>
---@param spec rocked.raw.Output
return function(dependencies, spec)
	if NEEDS_LUAROCKS[spec.build?.type or "builtin"] and not dependencies.luarocks then
		dependencies.luarocks = { luarocks = "luarocks", version = ">= 3.12" }
	end
end

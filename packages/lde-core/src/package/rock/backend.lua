--- Most backends of rocks use the inside of LuaRocks: its functions, what it has installed, or its other backends. So all
--- but those that lde has itself get the whole of it, except on Windows, where a few functions have to be enough.
const rocks = require("lde-core.fetch.rocks")

const OWN = { builtin = true, module = true, none = true, prebuilt = true, make = true, cmake = true, command = true } ---@type table<string, true>

--- LuaRocks is a rock too. The backend is only a module of it.
---@param dependencies table<string, lde.Dependency>
---@param spec rocked.raw.Output
return function(dependencies, spec)
	const name = spec.build?.type or "builtin"
	if OWN[name] then return end
	if (jit.os ~= "Windows" or name == "hooks") and not dependencies.luarocks then
		dependencies.luarocks = { luarocks = "luarocks", version = ">= 3.12" }
	end
	-- Some do not say it. With LuaRocks they are lucky if another rock has installed it before.
	const rock = "luarocks-build-" .. name
	for alias in pairs(dependencies) do
		if alias:find("^luarocks%-build%-") then return end
	end
	const isAsked, version = pcall(rocks.resolveBest, rock)
	if isAsked and version then dependencies[rock] = { luarocks = rock } end
end

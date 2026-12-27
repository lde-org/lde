--- What builds a rock. lde has some of the backends of LuaRocks itself, and each other one is a rock.
const rocks = require("lde-core.fetch.rocks")

const backend = {}

const OWN = { builtin = true, module = true, none = true, prebuilt = true, make = true, cmake = true, command = true } ---@type table<string, true>

---@param buildType string
---@return boolean
function backend.isOwn(buildType) return OWN[buildType] == true end

--- Some rocks do not say that they need their backend. With LuaRocks they are lucky if another rock has installed it before.
---@param dependencies table<string, lde.Dependency>
---@param spec rocked.raw.Output
function backend.addTo(dependencies, spec)
	const name = spec.build?.type or "builtin"
	if OWN[name] then return end
	for alias in pairs(dependencies) do
		if alias:find("^luarocks%-build%-") then return end
	end
	const rock = "luarocks-build-" .. name
	const isAsked, version = pcall(rocks.resolveBest, rock)
	if isAsked and version then dependencies[rock] = { luarocks = rock } end
end

return backend

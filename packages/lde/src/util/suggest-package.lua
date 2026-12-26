const luarocks = require("luarocks")

const client = require("lde-core.rocks.client")
const registry = require("lde-core.global.registry")

--- "not found" hint: a name missing from one registry may exist in the other, else point at `lde search`.
---@param name string
---@param wasRocks boolean # true when the luarocks lookup failed
local function suggestPackage(name, wasRocks)
	if wasRocks then
		local ok = pcall(registry.syncRegistry)
		if ok then
			const portfile = registry.lookupRegistryPackage(name)
			if portfile then
				return "This package exists in the lde registry: `lde add " .. name .. "`"
			end
		end
	else
		local manifest = client.getManifest()
		if manifest then
			const urls = luarocks.getRockspecUrls(manifest, name)
			if urls and next(urls) then
				return "This package exists on luarocks: `lde add rocks:" .. name .. "`"
			end
		end
	end

	return "Search available packages with: `lde search " .. name .. "`"
end

return suggestPackage

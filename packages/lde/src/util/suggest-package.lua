const manifests = require("rocked.manifest")

const registry = require("lde-core.fetch.registry")
const rocksClient = require("lde-core.fetch.rocks")

--- What to try when a package was not found: often it is on the other registry.
---@param name string
---@param wasRock boolean # Where it was not found.
---@return string hint
local function suggestPackage(name, wasRock)
	if wasRock then
		if pcall(registry.syncRegistry) and registry.lookupRegistryPackage(name) then
			return "This package exists in the lde registry: `lde add " .. name .. "`"
		end
	else
		const manifest = rocksClient.getManifest()
		if manifest and manifests.listBest(manifest, name)[1] then return "This package exists on luarocks: `lde add rocks:" .. name .. "`" end
	end
	return "Search available packages with: `lde search " .. name .. "`"
end

return suggestPackage

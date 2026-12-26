--- What a shell can offer that depends on the directory it is in.
const json = require("lde-core.base.json")
const manifest = require("lde-core.package.manifest")

const candidates = {}

--- The scripts of the package here.
---@return string[]
function candidates.scripts()
	const names = {} ---@type string[]
	const config = json.read(manifest.pathIn("."))
	for name in pairs(config and json.asObject(config.scripts) or {}) do names[#names + 1] = name end
	return names
end

return candidates

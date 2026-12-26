--- What a shell can offer that depends on the directory it is in.
const fs = require("fs")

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

--- Files and directories whose path starts like this. Directories end with a slash, so that one can go on.
---@param current string
---@return string[]
function candidates.files(current)
	const dir = current:match("^.*[/\\]") or ""
	const paths = {} ---@type string[]
	for entry in fs.readdir(dir ~= "" and dir or ".") or || -> nil do
		paths[#paths + 1] = dir .. entry.name .. (entry.type == "dir" and "/" or "")
	end
	return paths
end

return candidates

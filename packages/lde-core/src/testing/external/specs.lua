const fs = require("fs")
const path = require("path")

--- Whether a package has tests for busted, which looks for these if nothing tells it otherwise.
---@param dir string
---@return boolean
local function hasSpecs(dir)
	const specs = path.join(dir, "spec")
	return fs.exists(path.join(dir, ".busted")) or fs.isdir(specs) and fs.scan(specs, "**/*_spec.*")() ~= nil
end

return hasSpecs

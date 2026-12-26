--- Finds the packages with tests below a directory.
const fs = require("fs")
const path = require("path")

const Package = require("lde-core.package")

--- Whether a manifest is test data: it lies in the `tests` directory of another package.
---@param root string
---@param manifest string # Relative to the root.
---@return boolean
local function isFixture(root, manifest)
	const segments = {} ---@type string[]
	for segment in manifest:gmatch("[^/\\]+") do segments[#segments + 1] = segment end
	for index = 2, #segments - 1 do
		if segments[index] == "tests" then
			const owner = path.join(root, table.concat(segments, path.separator, 1, index - 1))
			if fs.exists(path.join(owner, "lde.json")) then return true end
		end
	end
	return false
end

--- Whether it lies in a directory like .git.
---@param manifest string
---@return boolean
local function isHidden(manifest)
	return manifest:match("^%.[^/\\]*[/\\]") ~= nil or manifest:match("[/\\]%.[^/\\]*[/\\]") ~= nil
end

---@param root string
---@return lde.Package[]
local function find(root)
	const packages = {} ---@type lde.Package[]

	---@param pattern string
	---@param hasTests fun(dir: string): boolean
	local function scan(pattern, hasTests)
		for manifest in fs.scan(root, "**" .. path.separator .. pattern) do
			if not isHidden(manifest) and not isFixture(root, manifest) then
				const dir = path.dirname(path.join(root, manifest))
				packages[#packages + 1] = hasTests(dir) and Package.open(dir) or nil
			end
		end
	end

	scan("lde.json", dir -> fs.isdir(path.join(dir, "tests")))
	scan("*.rockspec", dir -> not fs.exists(path.join(dir, "lde.json"))
		and (fs.isdir(path.join(dir, "spec")) or fs.exists(path.join(dir, ".busted"))))
	return packages
end

return find

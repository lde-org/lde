--- Finds the packages below a directory.
const fs = require("fs")
const path = require("path")

const hasSpecs = require("lde-core.testing.external.specs")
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

--- Nobody works on what is in there.
---@param name string
---@return boolean
local function isIgnored(name)
	return name == "target" or name == "node_modules" or name:sub(1, 1) == "."
end

--- Sorted by their directory.
---@param root string
---@param hasTests boolean? # Leaves out those without tests.
---@return lde.Package[]
local function find(root, hasTests)
	const packages = {} ---@type lde.Package[]

	---@param pattern string
	---@param isWanted fun(dir: string): boolean
	local function scan(pattern, isWanted)
		for manifest in fs.scan(root, "**/" .. pattern, { ignore = isIgnored }) do
			const dir = path.dirname(path.join(root, manifest))
			if not isFixture(root, manifest) and isWanted(dir) then packages[#packages + 1] = Package.open(dir) end
		end
	end

	scan("lde.json", dir -> not hasTests or fs.isdir(path.join(dir, "tests")) or hasSpecs(dir))
	scan("*.rockspec", dir -> not fs.exists(path.join(dir, "lde.json"))
		and (not hasTests or fs.isdir(path.join(dir, "spec")) or hasSpecs(dir)))
	table.sort(packages, |a, b| -> a:getDir() < b:getDir())
	return packages
end

return find

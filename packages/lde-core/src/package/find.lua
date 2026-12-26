const fs = require("fs")
const path = require("path")

const packages = require("lde-core.package")

--- Finds a package by its name in a directory, which may be a monorepo.
---@param dir string
---@param name string
---@param rockspec string?
---@return lde.Package?
---@return string? err
local function findPackage(dir, name, rockspec)
	if not fs.isdir(dir) then return nil, "There is no directory " .. dir end
	-- Most of the time it is the directory itself. The scan below opens the manifest of every fixture.
	const atRoot = packages.open(dir, rockspec)
	if atRoot and atRoot:getName() == name then return atRoot end

	-- lpm.json is what lde.json was called once.
	for _, manifest in ipairs({ "lde.json", "lpm.json" }) do
		for file in fs.scan(dir, "**" .. path.separator .. manifest) do
			const pkg = packages.open(path.join(dir, path.dirname(file)))
			if pkg and pkg:getName() == name then return pkg end
		end
	end

	return nil, "No package named '" .. name .. "' found in: " .. dir
end

return findPackage

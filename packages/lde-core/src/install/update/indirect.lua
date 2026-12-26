--- The dependencies of dependencies are only in the lockfile. Without their entries, the next install takes the newest
--- versions which are asked for.
const json = require("lde-core.base.json")

---@param package lde.Package
---@param name string? # Only this one.
---@return integer count
return function(package, name)
	const lockfile = package:readLockfile()
	if not lockfile then return 0 end
	const names = {} ---@type string[]
	const direct, forDevelopment = package:getDependencies(), package:getDevDependencies()
	for alias, entry in pairs(lockfile:getDependencies()) do
		const isIndirect = not direct[alias] and not forDevelopment[alias] and not entry.path
		if isIndirect and (not name or name == alias) then names[#names + 1] = alias end
	end
	for _, alias in ipairs(names) do json.setField(lockfile.raw.dependencies, alias, nil) end
	if #names > 0 then lockfile:save() end
	return #names
end

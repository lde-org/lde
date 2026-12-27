--- What the lockfile found out about a dependency, and what only an lde.json says: its version, its features.
---@param declared lde.Dependency
---@param locked lde.Dependency?
---@return lde.Dependency
local function pin(declared, locked)
	-- There is nothing to pin in a directory. Also, the lockfile has the path as the first package wrote it, which
	-- leads elsewhere from the directory of another one.
	if not locked or declared.path then return declared end
	-- It was a directory once, and is not any more.
	if locked.path then return declared end
	-- A commit in lde.json is what the user wants, whatever the lockfile has.
	if declared.commit and declared.commit ~= locked.commit then return declared end
	const merged = {} ---@type table<string, unknown>
	for key, value in pairs(declared) do merged[key] = value end
	for key, value in pairs(locked) do merged[key] = value end
	merged.optional, merged.features = declared.optional, declared.features
	return merged --[[@as lde.Dependency]]
end

return pin

--- What the lockfile says about a dependency, which counts more than what its entry in an lde.json leaves open.
const errors = require("lde-core.base.error")

---@param entry lde.Dependency
---@return boolean
local function hasSource(entry)
	return (entry.path or entry.git or entry.archive or entry.luarocks or entry.version) ~= nil
end

---@param alias string
---@param entry lde.Dependency
---@param locked lde.Dependency? # From the lockfile.
---@param isLocked boolean? # For --locked: it has to be there.
---@return lde.Dependency
local function pin(alias, entry, locked, isLocked)
	-- There is nothing to pin in a directory. Also, the lockfile has the path as the first package wrote it,
	-- which leads elsewhere from the directory of another one.
	if entry.path then return entry end
	-- A commit in lde.json is there for a reason.
	if locked and entry.commit and locked.commit ~= entry.commit then locked = nil end
	if not locked then
		if not isLocked then return entry end
		errors.raise("Lockfile is out of date: '" .. alias .. "' is not pinned. Run `lde sync` to update it.")
	end

	const pinned = {} ---@type lde.Dependency
	for field, value in pairs(hasSource(locked) and locked or entry) do pinned[field] = value end
	pinned.commit = locked.commit
	pinned.optional, pinned.features = entry.optional, entry.features
	return pinned
end

return pin

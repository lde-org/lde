--- A git dependency follows a branch. Which commit that was is only in the lockfile.
const repository = require("lde-core.fetch.git-repository")

---@param package lde.Package
---@param name string
---@param entry lde.Dependency
---@return boolean isUpdated
---@return string message
return function(package, name, entry)
	const config = package:readConfig()
	const declared = config.dependencies?.[name] or config.devDependencies?.[name]
	if declared?.commit then return false, "pinned in lde.json (" .. declared.commit:sub(1, 7) .. ")" end

	const latest, err = repository.resolveGitRef(assert(entry.git), entry.branch)
	if not latest then return false, "failed: " .. (err or "unknown error") end
	const current = entry.commit
	if current == latest then return false, "already up to date (" .. latest:sub(1, 7) .. ")" end

	const lockfile = package:readLockfile()
	const locked = lockfile and lockfile:getDependency(name)
	if lockfile and locked then
		locked.commit = latest
		lockfile:save()
	end
	return true, current and current:sub(1, 7) .. " → " .. latest:sub(1, 7) or "at " .. latest:sub(1, 7)
end

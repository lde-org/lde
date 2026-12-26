--- A range in lde.json stays, and the lockfile forgets which version it was. An exact version is changed in lde.json.
const semver = require("semver")

const edit = require("lde-core.package.edit")
const errors = require("lde-core.base.error")
const registry = require("lde-core.fetch.registry")

---@param package lde.Package
---@param name string
---@param entry lde.Dependency
---@return boolean isUpdated
---@return string message
return function(package, name, entry)
	registry.syncRegistry(true)
	const portfile, err = registry.lookupRegistryPackage(entry.name or name)
	if not portfile then return false, "registry error: " .. (err or "unknown error") end

	const wanted = assert(entry.version)
	const isExact = semver.isExact(wanted)
	const isFound, version, commit, _git, _branch, archive, sha256 = pcall(registry.resolveRegistryVersion, portfile,
		isExact and "^" .. wanted or wanted)
	if not isFound then return false, errors.message(version) end

	if isExact then
		if version == wanted then return false, "already up to date (" .. wanted .. ")" end
		edit.setVersion(package, name, version)
		return true, wanted .. " → " .. version
	end
	const lockfile = package:readLockfile()
	const locked = lockfile and lockfile:getDependency(name)
	if not lockfile or not locked or (locked.commit == commit and locked.archive == archive and locked.sha256 == sha256) then
		return false, "already up to date (" .. version .. ")"
	end
	edit.forget(package, name)
	return true, wanted .. " → " .. version
end

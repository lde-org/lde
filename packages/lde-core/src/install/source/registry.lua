--- A version in the registry of lde, which stands for a commit or for an archive.
const errors = require("lde-core.base.error")
const registry = require("lde-core.fetch.registry")
const archive = require("lde-core.install.source.archive")
const git = require("lde-core.install.source.git")

const registrySource = {}

---@param alias string
---@param entry lde.Dependency
---@return lde.install.GitSource | lde.install.ArchiveSource
function registrySource.create(alias, entry)
	const name = entry.name or alias
	registry.syncRegistry()
	const portfile, err = registry.lookupRegistryPackage(name)
	if not portfile then errors.raise("Registry lookup failed for '" .. alias .. "': " .. (err or "unknown error")) end

	const _, commit, url, branch, archiveUrl, sha256 = registry.resolveRegistryVersion(portfile, entry.version)
	if archiveUrl then return archive.new({ archive = archiveUrl, sha256 = sha256, rockspec = entry.rockspec }) end
	if not url then errors.raise("Registry package '" .. name .. "' has no git repository URL") end
	return git.create(alias, {
		git = url, commit = commit, branch = branch, sha256 = sha256, name = name, rockspec = entry.rockspec,
	})
end

return registrySource

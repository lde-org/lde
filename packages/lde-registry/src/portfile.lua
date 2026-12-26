--- What the registry knows about one package, and which of its versions is meant.
const semver = require("semver")

---@class lde.Portfile.VersionEntry
---@field commit string?
---@field git string? # If it is another repository than that of the package.
---@field branch string?
---@field archive string? # URL of a .tar.gz, instead of a commit.
---@field sha256 string? # Of the archive, which must have one.
---@field size integer? # Of the archive, in bytes.

---@alias lde.Portfile.Version string | lde.Portfile.VersionEntry # A string is a commit.

---@class lde.Portfile
---@field name string
---@field git string?
---@field versions table<string, lde.Portfile.Version>?
---@field branch string?
---@field description string?
---@field license string?
---@field authors string[]?
---@field tags string[]?
---@field dependencies table<string, string>?
---@field revoked string[]? # Versions which nobody shall install any more.

const portfiles = {}

--- Finds a version: an exact one, the newest one of a range, or the newest one of all.
---@param portfile lde.Portfile
---@param wanted string? # nil or "latest" is the newest one.
---@return string? version
---@return string? err
function portfiles.select(portfile, wanted)
	const name, versions = portfile.name, portfile.versions
	if not versions then return nil, "Package '" .. name .. "' has no versions in registry" end
	const isRevoked = {} ---@type table<string, boolean>
	for _, version in ipairs(portfile.revoked or {}) do isRevoked[version] = true end

	if wanted and versions[wanted] then
		if isRevoked[wanted] then return nil, "Version '" .. wanted .. "' of '" .. name .. "' has been revoked" end
		return wanted
	end
	-- An exact version never becomes another one.
	const isRange = wanted ~= nil and wanted ~= "latest"
	if isRange and semver.isExact(wanted) then
		return nil, "Version '" .. wanted .. "' of '" .. name .. "' not found in lde registry"
	end

	const available = {} ---@type table<string, lde.Portfile.Version>
	local newest ---@type string?
	for version, entry in pairs(versions) do
		if not isRevoked[version] then
			available[version] = entry
			if not newest or semver.compare(version, newest) > 0 then newest = version end
		end
	end
	if isRange then
		const best = semver.maxSatisfying(available, wanted)
		if not best then return nil, "No version of '" .. name .. "' satisfies: " .. wanted end
		return best
	end
	if newest then return newest end
	if next(isRevoked) then return nil, "All versions of '" .. name .. "' have been revoked" end
	return nil, "No versions available for package '" .. name .. "'"
end

--- Where a version is downloaded from. What it does not say itself is that of the package.
---@param portfile lde.Portfile
---@param version string
---@return lde.Portfile.VersionEntry
function portfiles.getSource(portfile, version)
	const entry = portfile.versions and portfile.versions[version]
	if not entry or type(entry) == "string" then
		return { commit = entry, git = portfile.git, branch = portfile.branch }
	end
	if entry.archive then return { archive = entry.archive, sha256 = entry.sha256, size = entry.size } end
	return {
		commit = entry.commit,
		git = entry.git or portfile.git,
		branch = entry.branch or portfile.branch,
		sha256 = entry.sha256,
	}
end

return portfiles

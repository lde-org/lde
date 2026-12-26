--- Adds a version to what the registry knows about a package. Nothing else in the file changes: other packages were
--- made with it.
const semver = require("semver")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")

const MAX_TAGS, MAX_TAG_LENGTH = 10, 32

const portfiles = {}

--- Where a version is: a commit, or an archive.
---@class lde.github.Source
---@field commit string?
---@field git string? # An https URL.
---@field branch string?
---@field archive string?
---@field sha256 string? # Of the archive, or of the one which the host makes of the commit.
---@field size integer?

--- A list from somebody's lde.json, cleaned up.
---@param tags unknown
---@return string[]?
---@return string? err
function portfiles.normalizeTags(tags)
	if type(tags) ~= "table" then return nil, "tags must be a list of strings" end
	const normalized, isKnown = {}, {} ---@type string[], table<string, true>
	for _, entry in ipairs(tags) do
		if type(entry) ~= "string" then return nil, "tags must be a list of strings" end
		const tag = entry:lower():match("^%s*(.-)%s*$") --[[@as string]]
		if tag ~= "" and not isKnown[tag] then
			if #tag > MAX_TAG_LENGTH or not tag:find("^[a-z][a-z0-9-]*$") then
				return nil, "Invalid tag '" .. tag .. "': at most " .. MAX_TAG_LENGTH .. " of a-z, 0-9 and -, a letter first"
			end
			isKnown[tag] = true
			normalized[#normalized + 1] = tag
		end
	end
	if #normalized > MAX_TAGS then return nil, "At most " .. MAX_TAGS .. " tags are allowed" end
	table.sort(normalized)
	return normalized
end

--- The registry only knows its own packages, so only those are listed.
---@param dependencies table<string, lde.Dependency>
---@return table<string, string>? # Name to version.
local function listDependencies(dependencies)
	const names = {} ---@type string[]
	for name, dependency in pairs(dependencies) do
		if dependency.version and not dependency.luarocks then names[#names + 1] = name end
	end
	if #names == 0 then return nil end
	table.sort(names)
	const listed = {} ---@type table<string, string>
	for _, name in ipairs(names) do json.setField(listed, name, assert(dependencies[name]).version) end
	return listed
end

---@param one string?
---@param other string?
---@return boolean
local function isSameRepository(one, other)
	if not one or not other then return one == other end
	return one:gsub("/+$", ""):gsub("%.git$", ""):lower() == other:gsub("/+$", ""):gsub("%.git$", ""):lower()
end

--- Whether the version is there already. It is an error if it is another one.
---@param version string
---@param known lde.Portfile.Version
---@param source lde.github.Source
local function checkSame(version, known, source)
	const entry = type(known) == "string" and { commit = known } or known --[[@as lde.Portfile.VersionEntry]]
	const commit = entry.commit
	local isSame = entry.archive == source.archive and entry.sha256 == source.sha256
	if not entry.archive and not source.archive and commit then
		isSame = commit:lower() == source.commit?.:lower() and (not entry.sha256 or entry.sha256 == source.sha256)
	end
	if isSame then return end
	const what = (entry.archive or source.archive) and "a different archive or SHA-256"
		or "commit " .. (commit and commit:sub(1, 7) or "unknown")
	errors.raise("Version " .. version .. " is already published with " .. what .. "; bump the version instead.")
end

--- What is written about the new version. Only what is not the same for the whole package.
---@param source lde.github.Source
---@param git string?
---@param branch string?
---@return lde.Portfile.Version
local function makeEntry(source, git, branch)
	const entry = {} ---@type lde.Portfile.VersionEntry
	const hasOwnGit, hasOwnBranch = not isSameRepository(source.git, git), source.branch ~= branch
	if source.archive then
		json.setField(entry, "archive", source.archive)
	else
		if not source.sha256 and not hasOwnGit and not hasOwnBranch then return assert(source.commit) end
		json.setField(entry, "commit", source.commit)
		if hasOwnGit then json.setField(entry, "git", source.git) end
		if hasOwnBranch then json.setField(entry, "branch", source.branch) end
	end
	json.setField(entry, "sha256", source.sha256)
	if source.archive then json.setField(entry, "size", source.size) end
	return entry
end

---@param versions table<string, lde.Portfile.Version>
---@return table<string, lde.Portfile.Version> # From the oldest to the newest.
local function sort(versions)
	const names, sorted = {}, {} ---@type string[], table<string, lde.Portfile.Version>
	for version in pairs(versions) do names[#names + 1] = version end
	table.sort(names, |one, other| -> semver.compare(one, other) < 0)
	for _, version in ipairs(names) do json.setField(sorted, version, versions[version]) end
	return sorted
end

---@param existing lde.Portfile?
---@param config lde.Package.Config
---@param source lde.github.Source
---@return lde.Portfile? # Nothing if this version is published already.
function portfiles.addVersion(existing, config, source)
	const known = existing and existing.versions or {}
	const published = known[config.version]
	if published then return checkSame(config.version, published, source) end

	-- Where the package comes from stays as it was, as older versions rely on it.
	const git, branch = existing?.git or source.git, existing and existing.branch or source.branch
	const versions = { [config.version] = makeEntry(source, git, branch) } ---@type table<string, lde.Portfile.Version>
	for version, entry in pairs(known) do versions[version] = entry end

	const tags, tagError = portfiles.normalizeTags(config.tags or existing?.tags or {})
	if not tags then errors.raise(tagError) end
	const portfile = {} ---@type lde.Portfile
	json.setField(portfile, "name", config.name)
	json.setField(portfile, "description", config.description or existing?.description)
	json.setField(portfile, "license", config.license or existing?.license)
	json.setField(portfile, "authors", config.authors or existing?.authors)
	json.setField(portfile, "tags", #tags > 0 and tags or nil)
	json.setField(portfile, "git", git)
	json.setField(portfile, "branch", branch)
	json.setField(portfile, "versions", sort(versions))
	json.setField(portfile, "revoked", existing?.revoked)
	if config.dependencies then
		json.setField(portfile, "dependencies", listDependencies(config.dependencies))
	else
		json.setField(portfile, "dependencies", existing?.dependencies)
	end
	return portfile
end

return portfiles

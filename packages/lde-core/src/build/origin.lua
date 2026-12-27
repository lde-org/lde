--- Where a downloaded package is from. That decides what an approval of the user is for, so it has to be something
--- another package cannot claim:
---
--- - a name in the registry, if the registry has this very commit or archive as a version of it
--- - a rock of luarocks.org, if that is what its rockspec there names as the source
--- - otherwise the exact commit or archive, and nothing newer. A URL alone is not enough: GitHub also answers with
---   commits of forks, which anybody can make.
const fs = require("fs")

const git = require("lde-core.fetch.git")
const gitUrl = require("lde-core.fetch.git-url")
const dirs = require("lde-core.home.dirs")
const config = require("lde-core.home.config")
const provenance = require("lde-core.fetch.provenance")
const registry = require("lde-core.fetch.registry")

---@class lde.build.Origin
---@field id string? # nil if it is not known, so that nothing can be remembered.
---@field name string
---@field place string # To show.

const origin = {}

--- Whether the registry says that this is a version of the package.
---@param name string
---@param source lde.fetch.Provenance
---@return boolean
local function isPublished(name, source)
	-- With a lockfile, nobody needed the registry so far.
	pcall(registry.syncRegistry)
	const isFound, portfile = pcall(registry.lookupRegistryPackage, name)
	if not isFound or type(portfile) ~= "table" then return false end
	const repository = portfile.git --[[@as string?]]
	for _, entry in pairs(portfile.versions or {}) do
		const version = (type(entry) == "string" and { commit = entry } or entry) --[[@as { commit: string?, git: string?, archive: string?, sha256: string? }]]
		if version.archive then
			if version.archive == source.archive and version.sha256 ~= nil and version.sha256 == source.sha256 then return true end
		elseif source.git and version.commit and version.commit == source.commit then
			const url = version.git or repository
			if url and gitUrl.normalizeGitUrl(url) == gitUrl.normalizeGitUrl(source.git) then return true end
		end
	end
	return false
end

const ROCKS = "https://luarocks.org/"

--- Whether this is what luarocks.org has under this name. Else a dependency could name a rockspec of there, and bring a
--- source of its own.
---@param rock lde.Rock
---@param source lde.fetch.Provenance
---@return boolean
local function isRockOf(rock, source)
	const file = ROCKS .. (rock.spec.package or ""):lower() .. "-" .. (rock.spec.version or "")
	if source.archive == file .. ".src.rock" or source.archive == file .. ".all.rock" then return true end
	const wanted = rock.spec.source
	if source.rockspec ~= file .. ".rockspec" or not wanted then return false end
	if source.archive then return source.archive == wanted.url end
	const tag, commit = wanted.tag, source.commit
	if not source.git or not tag or not commit or gitUrl.normalizeGitUrl(source.git) ~= gitUrl.normalizeGitUrl(wanted.url) then return false end
	const known = git.readCommit(source.git, tag)
	if known then return known == commit end
	-- With a lockfile, nobody needed to know the commit of the tag so far.
	const isResolved, resolved = pcall(git.resolveCommit, source.git, tag)
	return isResolved and resolved == commit
end

---@param package lde.Package
---@return lde.build.Origin? # nil for what the user works on.
function origin.of(package)
	const dir, name = package:getDir(), package:getName()
	if not dirs.isShared(dir) then return nil end
	const source, below = provenance.find(dir)
	if not source then return { name = name, place = dir } end
	if package.rock and isRockOf(package.rock, source) then
		return { id = "rocks:" .. name:lower(), name = name, place = "luarocks.org, " .. (source.git or source.archive or "") }
	end
	if not package.rock and isPublished(name, source) then
		return { id = "registry:" .. config().registry .. "#" .. name, name = name, place = "the registry, " .. (source.git or source.archive or "") }
	end
	if source.git and source.commit then
		const place = gitUrl.normalizeGitUrl(source.git) .. "#" .. source.commit
		return { id = "git:" .. place .. below, name = name, place = place }
	end
	const content = not source.sha256 and source.file and fs.read(source.file) or nil
	const sha256 = source.sha256 or content and require("util.sha256").sumhexa(content) or nil
	return { id = sha256 and "archive:" .. (source.archive or "") .. "#" .. sha256 .. below or nil, name = name, place = source.archive or dir }
end

return origin

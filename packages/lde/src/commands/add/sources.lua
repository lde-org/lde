--- Where a new dependency can come from. Each source checks that the package is there, so that a wrong name or
--- address is an error now and not at the next install.
const fs = require("fs")
const path = require("path")
const semver = require("semver")

const archiveCache = require("lde-core.fetch.archive")
const errors = require("lde-core.base.error")
const gitCache = require("lde-core.fetch.git")
const registry = require("lde-core.fetch.registry")
const repository = require("lde-core.fetch.git-repository")
const rocks = require("lde-core.install.rocks")
const rocksClient = require("lde-core.fetch.rocks")
const suggestPackage = require("lde.util.suggest-package")

---@alias lde.add.Kind "path" | "git" | "rock" | "registry"

---@class lde.add.Request
---@field name string # In lde.json.
---@field kind lde.add.Kind? # If the user said it.
---@field place string? # A path, or the URL of a repository.
---@field version string?
---@field branch string?
---@field commit string?

---@class lde.add.Found
---@field entry lde.Dependency # For lde.json.
---@field pin lde.Dependency? # For the lockfile.
---@field dir string? # The package itself, if it is on this machine. This is where the next install looks, too.

---@alias lde.add.Source fun(request: lde.add.Request, pkg: lde.Package): lde.add.Found

---@param place string
---@return string?
local function localDirectory(place)
	return fs.isdir(place) and path.normalize(place) or nil
end

---@param request lde.add.Request
---@param pkg lde.Package
---@return lde.add.Found
local function fromPath(request, pkg)
	const place = assert(request.place)
	return { entry = { path = place }, dir = path.resolve(pkg:getDir(), path.normalize(place)) }
end

---@param request lde.add.Request
---@return lde.add.Found
local function fromGit(request)
	const url, branch, commit = assert(request.place), request.branch, request.commit
	const entry = { git = url, branch = branch, commit = commit } ---@type lde.Dependency
	-- With a commit there is nothing to ask the server.
	if commit then return { entry = entry, pin = { git = url, branch = branch, commit = commit }, dir = localDirectory(url) } end

	const head, err = repository.resolveGitRef(url, branch)
	if not head then
		errors.raise("Failed to resolve '" .. (branch or "HEAD") .. "' for " .. url .. ": " .. (err or "unknown error"),
			{ hint = "Double-check the repository URL. It may not exist or may require authentication." })
	end ---@cast head -nil
	const isFetched, dir = pcall(gitCache.getOrInitGitRepo, request.name, url, branch, head)
	return {
		entry = entry,
		pin = { git = url, branch = branch, commit = head },
		dir = isFetched and dir or localDirectory(url),
	}
end

---@param request lde.add.Request
---@return lde.add.Found
local function fromLuarocks(request)
	const name = request.name
	const rock, err = rocks.open(name, request.version)
	if not rock then errors.raise(err, { hint = suggestPackage(name, true) }) end ---@cast rock -nil
	const version = request.version == "latest" and rocksClient.resolveBest(name, "latest") or request.version
	return { entry = { luarocks = name, version = version }, dir = rock.dir }
end

---@param request lde.add.Request
---@return lde.add.Found
local function fromRegistry(request)
	const name, wanted = request.name, request.version
	registry.syncRegistry(true)
	const portfile, err = registry.lookupRegistryPackage(name)
	if not portfile then errors.raise(err, { hint = suggestPackage(name, false) }) end ---@cast portfile -nil
	const version, commit, git, branch, archive, sha256 = registry.resolveRegistryVersion(portfile, wanted)

	---@return string?
	local function fetch()
		if archive then
			const dir, sourceDir = archiveCache.getOrInitArchive(archive, nil, nil, sha256)
			return sourceDir or dir
		end
		return git and gitCache.getOrInitGitRepo(name, git, branch, commit, nil, sha256) or nil
	end
	local dir ---@type string?
	if sha256 then
		-- What was published has to be what arrives.
		dir = fetch()
	else
		const isFetched, result = pcall(fetch)
		dir = isFetched and result or git and localDirectory(git) or nil
	end

	-- One version becomes a range, so that later installs get newer ones which are compatible.
	const isRange = wanted ~= nil and wanted ~= "latest" and not semver.isExact(wanted)
	return { entry = { version = isRange and wanted or "^" .. version }, dir = dir }
end

---@param kind lde.add.Kind
---@return lde.add.Source
return function(kind)
	if kind == "path" then return fromPath end
	if kind == "git" then return fromGit end
	return kind == "rock" and fromLuarocks or fromRegistry
end

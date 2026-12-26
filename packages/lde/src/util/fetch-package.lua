--- Gets a package to run or to install, which is no dependency of anything: from the registry, luarocks, a git
--- repository or a directory.
const env = require("env")
const fs = require("fs")
const path = require("path")

const archiveCache = require("lde-core.fetch.archive")
const errors = require("lde-core.base.error")
const findPackage = require("lde-core.package.find")
const gitCache = require("lde-core.fetch.git")
const gitUrl = require("lde-core.fetch.git-url")
const Package = require("lde-core.package")
const parseName = require("lde.util.package-name")
const registry = require("lde-core.fetch.registry")
const rocks = require("lde-core.install.rocks")
const suggestPackage = require("lde.util.suggest-package")

---@class lde.PackageSource
---@field git string? # URL
---@field path string?
---@field isOffline boolean? # Use only what was downloaded before.

--- The next argument, unless it is for the program: `lde x --path tool -- --help`.
---@param args clap.Args
---@return string?
local function popName(args)
	if args:peek() == "--" then return nil end
	return args:pop()
end

--- One package of a directory, which may be a monorepo.
---@param dir string
---@param name string?
---@return lde.Package?
---@return string? err
local function open(dir, name)
	if name then return findPackage(dir, name) end
	return Package.open(dir)
end

---@param url string
---@param name string?
---@return lde.Package?
---@return string? err
local function fromGit(url, name)
	const cloneUrl, branch = gitUrl.parseGitUrl(url)
	return open((gitCache.getOrInitGitRepo(gitUrl.repoNameFromUrl(cloneUrl), cloneUrl, branch)), name)
end

---@param name string
---@param version string?
---@param isOffline boolean
---@return lde.Package?
---@return string? err
---@return string? hint
local function fromRegistry(name, version, isOffline)
	if not isOffline then
		registry.syncRegistry(version == "latest")
	elseif not fs.exists(registry.getRegistryDir()) then
		return nil, "offline: lde registry is not cached (run `lde x " .. name .. "` online once to cache it)"
	end
	const portfile, err = registry.lookupRegistryPackage(name)
	if not portfile then return nil, err, suggestPackage(name, false) end

	const _, commit, git, branch, archive, sha256 = registry.resolveRegistryVersion(portfile, version)
	if archive then
		const isDone, dir, sourceDir = pcall(archiveCache.getOrInitArchive, archive, isOffline, nil, sha256)
		if not isDone then return nil, errors.message(dir) end
		return findPackage(sourceDir or dir, name)
	end
	if not git then return nil, "Registry entry for '" .. name .. "' has no git or archive source" end
	if isOffline then
		const dir = gitCache.getGitRepoDir(name, assert(commit))
		if fs.exists(dir) then return findPackage(dir, name) end
		return nil, "offline: '" .. name .. "' is not cached locally (run `lde x " .. name .. "` online once to cache it)"
	end
	return findPackage((gitCache.getOrInitGitRepo(name, git, branch, commit, nil, sha256)), name)
end

--- Takes the name of the package out of the arguments. With --git and --path it is optional.
---@param args clap.Args
---@param source lde.PackageSource
---@return lde.Package?
---@return string? err
---@return string? hint
local function fetchPackage(args, source)
	if source.git then return fromGit(source.git, popName(args)) end
	if source.path then return open(path.resolve(env.cwd(), source.path), popName(args)) end

	const text = args:pop()
	if not text then return nil, "no name" end
	const wanted, err = parseName(text)
	if not wanted then return nil, err end
	if wanted.url then return fromGit(wanted.url, wanted.name or popName(args)) end

	const name = assert(wanted.name)
	const isOffline = source.isOffline == true
	if isOffline and wanted.version == "latest" then
		return nil, "Cannot resolve '@latest' offline (it always checks for the newest version)"
	end
	if wanted.kind == "registry" then return fromRegistry(name, wanted.version, isOffline) end
	const pkg, openErr = rocks.open(name, wanted.version, isOffline)
	return pkg, openErr, not pkg and not isOffline and suggestPackage(name, true) or nil
end

return fetchPackage

--- lde's registry: a git repository with a file for each package, `packages/<name>.json`.
const fs = require("fs")
const path = require("path")

const checkName = require("lde-registry.name")
const portfiles = require("lde-registry.portfile")
const uniqueSuffix = require("util.system").uniqueSuffix

--- How long the local copy is used without asking for a newer one, in seconds. Each command is a process of its own,
--- and most of them sync.
const MAX_AGE = 60 * 60
const LOCK_SECONDS = 30

---@class lde.Registry.Repository
---@field updateSubmodules fun(self: lde.Registry.Repository): unknown
---@field pull fun(self: lde.Registry.Repository): unknown
---@field free fun(self: lde.Registry.Repository)

---@class lde.Registry.Git
---@field clone fun(url: string, dir: string, branch: string?, depth: integer?): lde.Registry.Repository?, string?
---@field open fun(dir: string): lde.Registry.Repository?, string?

---@class lde.Registry.Options
---@field dirFn fun(): string # Where the local copy is. It may change, with --tree.
---@field url string
---@field git fun(): lde.Registry.Git # Only called if there is something to sync.
---@field decodeJson fun(content: string): table<string, unknown>?, string?
---@field raise fun(message: string): never

---@class lde.Registry: lde.Registry.Options
---@field private isSynced boolean? # Whether it may use the network, and has a local copy.
---@field private isNewest boolean? # Whether it asked for changes already.
const Registry = {}
Registry.__index = Registry

---@param options lde.Registry.Options
---@return lde.Registry
function Registry.new(options)
	return setmetatable({
		dirFn = options.dirFn, url = options.url, git = options.git, decodeJson = options.decodeJson,
		raise = options.raise,
	}, Registry)
end

---@return string
function Registry:getDir()
	return self.dirFn()
end

--- Where a local copy is from.
---@param dir string
---@return string?
local function readOrigin(dir)
	const config = fs.read(path.join(dir, ".git", "config"))
	const url = config and config:match('%[remote "origin"%][^%[]-url%s*=%s*([^\r\n]+)')
	return url and (url:gsub('^"(.*)"%s*$', "%1"):gsub("\\\\", "\\"))
end

---@private
---@param dir string
---@param isReplacing boolean # The copy of another registry.
function Registry:clone(dir, isReplacing)
	-- Several processes may start together without a local copy. Each clones beside its place, and the first one
	-- moves its clone there: nobody ever sees half of one.
	const staging = dir .. ".tmp" .. uniqueSuffix()
	-- Without its history, if the server can do that. One on this machine cannot.
	local repo, err = self.git().clone(self.url, staging, nil, 1)
	if not repo and err and err:find("shallow", 1, true) then
		fs.rmdir(staging)
		repo, err = self.git().clone(self.url, staging)
	end
	if not repo then
		fs.rmdir(staging)
		self.raise("Failed to clone lde registry: " .. (err or "unknown error"))
	end
	repo:updateSubmodules()
	-- Windows does not move a directory with open files.
	repo:free()
	if isReplacing then fs.rmdir(dir) end
	if fs.move(staging, dir) then return end
	fs.rmdir(staging)
	if not fs.exists(dir) then self.raise("Failed to move the cloned lde registry into " .. dir) end
end

--- Gets what is new. If nothing is, that costs one small request.
---@private
function Registry:pull()
	if self.isNewest then return end
	self.isNewest = true
	const dir = self:getDir()
	const lastFetch = self:getLastFetch()
	-- Several processes may want this at the same time. The others then have what the first one got.
	const lock = fs.lock(dir, { timeout = LOCK_SECONDS })
	if self:getLastFetch() == lastFetch then
		const repo = self.git().open(dir)
		if repo then repo:pull() end
	end
	if lock then lock:unlock() end
end

---@private
---@return number # When git asked for changes the last time.
function Registry:getLastFetch()
	-- Each fetch of git writes this file.
	const stat = fs.stat(path.join(self:getDir(), ".git", "FETCH_HEAD"))
	return stat and tonumber(stat.modifyTime) or 0
end

--- Makes the local copy, or brings it up to date if it is old. Without network the old one is used.
---@param isNewestNeeded boolean? # For commands which look for new versions. All others only do if something is missing.
function Registry:sync(isNewestNeeded)
	if self.isSynced and not isNewestNeeded then return end
	const isFirst = not self.isSynced
	self.isSynced = true

	const dir = self:getDir()
	const origin = isFirst and readOrigin(dir)
	if not fs.exists(dir) or origin and origin ~= self.url then
		self.isNewest = true
		return self:clone(dir, fs.exists(dir))
	end
	-- A registry on this machine costs nothing to ask, and whoever has one is working on it.
	if isNewestNeeded or fs.isdir(self.url) or os.time() - self:getLastFetch() >= MAX_AGE then self:pull() end
end

--- What is wrong with the name of a package, if something is.
---@param name string
---@return string? problem
function Registry:validateName(name)
	return checkName(name)
end

---@param name string
---@return lde.Portfile?
---@return string? err
function Registry:lookup(name)
	const problem = checkName(name)
	if problem then return nil, "Invalid package name '" .. name .. "': " .. problem end

	const file = path.join(self:getDir(), "packages", (name:gsub("/", path.separator))) .. ".json"
	local content = fs.read(file)
	if not content and self.isSynced and not self.isNewest then
		-- It may have been published since.
		self:pull()
		content = fs.read(file)
	end
	if not content then return nil, "Package '" .. name .. "' not found in lde registry" end
	const portfile, err = self.decodeJson(content)
	if not portfile then return nil, "Invalid portfile for '" .. name .. "': " .. (err or "invalid JSON") end
	return portfile --[[@as lde.Portfile]]
end

--- Finds a version, and where it is downloaded from. Raises if there is none.
---@param portfile lde.Portfile
---@param wanted string? # An exact version or a range. nil or "latest" is the newest one.
---@return string version
---@return string? commit
---@return string? git
---@return string? branch
---@return string? archive
---@return string? sha256
function Registry:resolveVersion(portfile, wanted)
	local version, err = portfiles.select(portfile, wanted)
	if not version and self.isSynced and not self.isNewest then
		self:pull()
		portfile = self:lookup(portfile.name) or portfile
		version, err = portfiles.select(portfile, wanted)
	end
	if not version then self.raise(err or "No version found") end ---@cast version -nil
	const source = portfiles.getSource(portfile, version)
	return version, source.commit, source.git, source.branch, source.archive, source.sha256
end

return Registry

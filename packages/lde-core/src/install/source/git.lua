--- A commit of a git repository, in which the package may be anywhere.
const fs = require("fs")

const git = require("lde-core.fetch.git")
const provenance = require("lde-core.fetch.provenance")
const repository = require("lde-core.fetch.git-repository")
const cache = require("lde-core.fetch.cache")
const gitUrl = require("lde-core.fetch.git-url")
const findPackage = require("lde-core.package.find")

---@class lde.install.GitSource
---@field key string
---@field private name string # Of the package.
---@field private entry lde.Dependency
---@field private url string
---@field private commit string? # Asked for when it is needed, as this takes a moment.
---@field private isRelease boolean # Its tag never moves.
---@field private refs lde.install.File? # Where the server says which commits there are.
const GitSource = {}
GitSource.__index = GitSource

--- Without the commit: two packages may want one repository from different times, and get the same.
---@param url string
---@return string
local function keyOf(url)
	return "git:" .. (url:find("://", 1, true) and gitUrl.normalizeGitUrl(url) or url)
end

---@param alias string
---@param entry lde.Dependency
---@param _ string?
---@param isRelease boolean?
---@return lde.install.GitSource
function GitSource.create(alias, entry, _, isRelease)
	const url = assert(entry.git)
	return setmetatable({
		key = keyOf(url), name = entry.name or alias, entry = entry, url = url, commit = entry.commit,
		isRelease = isRelease == true and entry.branch ~= nil,
	}, GitSource)
end

---@private
---@return string?
function GitSource:findKnownCommit()
	return self.commit or self.isRelease and git.readCommit(self.url, assert(self.entry.branch)) or nil
end

---@private
---@return string
function GitSource:getCommit()
	self.commit = self:findKnownCommit()
	if self.commit then return self.commit end
	const url, branch = self.url, self.entry.branch
	const refs = self.refs and fs.read(self.refs.file)
	if refs then fs.delete(self.refs.file) end
	const commit = refs and repository.findRef(refs, branch) or git.resolveCommit(url, branch)
	if self.isRelease then git.rememberCommit(url, assert(branch), commit) end
	self.commit = commit
	return commit
end

---@return string
function GitSource:directory() return git.getGitRepoDir(self.name, self:getCommit()) end

---@return lde.install.File?
function GitSource:metadata()
	self.commit = self:findKnownCommit()
	if self.commit or self.refs then return nil end
	self.refs = git.getRefsFile(self.url)
	return self.refs
end

function GitSource:dependencies() return nil end

function GitSource:needsCompiler() return false end

---@return boolean
function GitSource:isFetched() return cache.isComplete(self:directory()) end

---@return lde.install.File?
function GitSource:content()
	if self:isFetched() then return nil end
	const artifact = git.artifact(self.name, self.url, self:getCommit(), self.entry.sha256)
	return artifact and not artifact:isDownloaded() and artifact or nil
end

---@param activity lde.Activity?
---@return boolean? isDone
---@return string? err
function GitSource:fetch(activity)
	return git.fetch(self.name, self.url, self:getCommit(), self.entry.branch, self.entry.sha256, activity)
end

---@return lde.fetch.Provenance
function GitSource:getProvenance() return { git = self.url, commit = self:getCommit() } end

---@return lde.Package?
---@return string? err
function GitSource:open()
	provenance.note(self:directory(), self:getProvenance())
	return findPackage(self:directory(), self.name, self.entry.rockspec)
end

---@return lde.Dependency
function GitSource:lock()
	const entry = self.entry
	return {
		git = self.url, commit = self:getCommit(), branch = entry.branch, sha256 = entry.sha256, rockspec = entry.rockspec,
	}
end

return GitSource

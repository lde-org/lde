--- The cache of git repositories. There is a directory for each commit.
const path = require("path")

const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")
const dirs = require("lde-core.home.dirs")
const Artifact = require("lde-core.fetch.artifact")
const cache = require("lde-core.fetch.cache")
const gitUrl = require("lde-core.fetch.git-url")
const repository = require("lde-core.fetch.git-repository")

const git = {}

--- A package "ns/name" gets a directory in one for its namespace, so that it is not taken for "ns_name".
---@param repoName string
---@param commit string
---@return string
function git.getGitRepoDir(repoName, commit)
	const name = repoName:gsub("[^%w_%-/]", "_"):gsub("/", path.separator)
	return path.join(dirs.getGitCacheDir(), name .. "-" .. dirs.sanitize(commit))
end

---@param url string
---@param branch string?
---@return string commit
function git.resolveCommit(url, branch)
	const commit, err = repository.resolveGitRef(url, branch)
	if not commit then errors.raise("Failed to resolve '" .. (branch or "HEAD") .. "' for " .. url .. ": " .. (err or "")) end
	return commit
end

--- The archive which the host makes of a commit.
---@param repoName string
---@param url string
---@param commit string
---@param sha256 string?
---@return lde.fetch.Artifact? # nil if the host has none, so that it has to be cloned.
function git.artifact(repoName, url, commit, sha256)
	const tarballUrl = gitUrl.tarballUrl(url, commit)
	return tarballUrl and Artifact.new(tarballUrl, git.getGitRepoDir(repoName, commit), true, { sha256 = sha256 })
end

---@param repoName string
---@param url string
---@param commit string
---@param branch string? # Where the commit is.
---@param sha256 string? # Of the archive.
---@param activity lde.Activity?
---@return boolean? isDone
---@return string? err
function git.fetch(repoName, url, commit, branch, sha256, activity)
	const artifact = git.artifact(repoName, url, commit, sha256)
	if artifact then return artifact:fetch(activity) end

	const dir = git.getGitRepoDir(repoName, commit)
	if cache.isComplete(dir) then return true end
	if sha256 then
		return nil, "Cannot verify the published SHA-256 for '" .. repoName
			.. "': this host has no archive endpoint, only git clone"
	end
	const isDone, err = cache.create(dir, |staged| -> repository.clone(url, staged, commit, branch, activity))
	if not isDone then return nil, "Failed to clone git repository: " .. (err or "unknown error") end
	return true
end

--- Downloads a commit, unless that was done before.
---@param repoName string
---@param url string
---@param branch string?
---@param commit string? # By default the newest one of the branch.
---@param isOffline boolean?
---@param sha256 string? # Of the archive of the commit.
---@return string dir
---@return string commit
function git.getOrInitGitRepo(repoName, url, branch, commit, isOffline, sha256)
	if not commit then
		if isOffline then errors.raise("offline: cannot resolve '" .. (branch or "HEAD") .. "' for " .. url) end
		commit = git.resolveCommit(url, branch)
	end

	const dir = git.getGitRepoDir(repoName, commit)
	if cache.isComplete(dir) then return dir, commit end
	if isOffline then
		errors.raise("offline: '" .. repoName .. "' is not cached locally (run once online to cache it)")
	end
	const activity = progress.start(repoName, { info = "downloading" })
	const isDone, err = git.fetch(repoName, url, commit, branch, sha256, activity)
	activity:finish(isDone and "Downloaded " .. repoName or nil)
	if not isDone then errors.raise(err) end
	return dir, commit
end

return git

--- What the URL of a git repository says.
const path = require("path")

const gitUrl = {}

--- Hosts which have a tar.gz of each commit. That is a lot faster than to clone.
---@type table<string, string>
const HOSTS = {
	["github.com"] = "{repository}/archive/{commit}.tar.gz",
	["codeberg.org"] = "{repository}/archive/{commit}.tar.gz",
	["bitbucket.org"] = "{repository}/get/{commit}.tar.gz",
	["gitlab.com"] = "{repository}/-/archive/{commit}/{name}-{commit}.tar.gz",
}

---@param url string
---@param commit string
---@return string? # nil if the host has none.
function gitUrl.tarballUrl(url, commit)
	const host = url:match("^https?://([^/]+)/")
	const template = host and HOSTS[host]
	if not template then return nil end
	const repository = url:gsub("%.git$", ""):gsub("/tree/.*$", ""):gsub("/$", "")
	return (template:gsub("{(%w+)}", { repository = repository, commit = commit, name = path.basename(repository) }))
end

--- The same for all ways to write the URL of a repository.
---@param url string
---@return string
function gitUrl.normalizeGitUrl(url)
	-- LuaRocks lets git handle it, which finds the repository in "…/name/.git" as well.
	const normalized = url:gsub("^git%+", ""):gsub("^git://", "https://"):gsub("/+%.git$", ""):gsub("/+$", "")
	return normalized:match("%.git$") and normalized or normalized .. ".git"
end

--- Takes the URL of a branch on GitHub apart.
---@param url string
---@return string cloneUrl
---@return string? branch
function gitUrl.parseGitUrl(url)
	const repository, branch = url:match("^(https://github%.com/[^/]+/[^/]+)/tree/(.+)$")
	if repository and branch then return repository .. ".git", branch end
	return url
end

---@param url string
---@return string
function gitUrl.repoNameFromUrl(url)
	const trimmed = url:gsub("/+$", "")
	return trimmed:match("([^/]+)%.git$") or trimmed:match("([^/]+)$") or trimmed
end

return gitUrl

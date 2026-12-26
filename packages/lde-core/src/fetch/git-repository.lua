--- What needs git itself: refs of a server, clones, and the repository a package is in.
const fs = require("fs")
const util = require("util")

const git2 = util.lazy(|| -> require("git2-sys"))

const repository = {}

--- The commit of a branch or of a tag.
---@param url string
---@param ref string? # By default HEAD.
---@return string? commit
---@return string? err
function repository.resolveGitRef(url, ref)
	-- A tag can be an object of its own. "^{}" is the commit it is for.
	const names = (not ref or ref == "" or ref == "HEAD") and { "HEAD" }
		or { "refs/heads/" .. ref, "refs/tags/" .. ref .. "^{}", "refs/tags/" .. ref }
	local err ---@type string?
	for _, name in ipairs(names) do
		local commit
		commit, err = git2().lsRemote(url, name)
		if type(commit) == "string" then return commit end
	end
	return nil, err
end

--- What libgit2 calls while it clones.
---@param activity lde.Activity
---@return fun(stats: ffi.ptr<git_indexer_progress>)
local function reportTo(activity)
	return function(stats)
		if stats.total_objects > 0 then
			activity:update({ done = tonumber(stats.indexed_objects), total = tonumber(stats.total_objects) })
		else
			activity:update({ done = tonumber(stats.received_bytes), isBytes = true })
		end
	end
end

--- Clones a commit, with as little of the history as the server allows: just the branch, the default branch if
--- `branch` is the name of a tag, and everything if the commit is an older one, or the server is a directory.
---@param url string
---@param dir string
---@param commit string
---@param branch string?
---@param activity lde.Activity?
---@return boolean? isDone
---@return string? err
function repository.clone(url, dir, commit, branch, activity)
	const onProgress = activity and reportTo(activity)
	const attempts = { { depth = 1 }, {} } ---@type { branch: string?, depth: integer? }[]
	if branch then table.insert(attempts, 1, { branch = branch, depth = 1 }) end
	local err ---@type string?
	for _, attempt in ipairs(attempts) do
		-- libgit2 wants an empty directory.
		fs.rmdir(dir)
		local repo
		repo, err = git2().clone(url, dir, attempt.branch, attempt.depth, onProgress)
		if repo then
			local isDone
			isDone, err = repo:checkout(commit)
			-- Windows can not rename a directory with open files.
			repo:free()
			if isDone then return true end
		elseif not attempt.branch and not (err and err:find("shallow", 1, true)) then
			break
		end
	end
	return nil, err
end

--- The repository around a directory, which may be a package in a monorepo.
---@param dir string
---@return git2.Repo?
---@return string? err
function repository.openEnclosingRepo(dir)
	const found, err = git2().discover(dir)
	if not found then return nil, err end
	return git2().open(found)
end

return repository

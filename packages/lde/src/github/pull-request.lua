--- Changes one file of a repository with a pull request, without a clone of it.
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const system = require("util.system")

const pullRequests = {}

--- Forks are made in the background.
const FORK_ATTEMPTS, FORK_MILLISECONDS = 10, 1000
const BRANCH_ATTEMPTS = 5

---@class lde.github.Change
---@field repository string # "owner/name"
---@field base string # The branch to change.
---@field branch string # The new one. It gets a number if there is one already.
---@field title string
---@field body string
---@field file string
---@field content string

---@param data table<string, unknown>
---@param name string? # Of an object which has it, or else `data` itself.
---@return string
local function getSha(data, name)
	const object = name and json.asObject(data[name]) or data
	const sha = json.asString(object.sha)
	if not sha then errors.raise("GitHub returned an answer without a hash") end
	return sha
end

--- Makes a copy of the repository which the user may write to, or brings it up to date.
---@param api lde.github.Api
---@param repository string
---@param base string
---@return string fork # "user/name"
function pullRequests.fork(api, repository, base)
	const fork = json.asString(api:post("/repos/" .. repository .. "/forks", { default_branch_only = true }, "fork the registry").full_name)
	if not fork then errors.raise("Could not fork the registry: unexpected response") end
	-- A new one is up to date already, and says so with an error.
	api:send("POST", "/repos/" .. fork .. "/merge-upstream", { branch = base })
	for _ = 1, FORK_ATTEMPTS do
		if api:send("GET", "/repos/" .. fork .. "/git/ref/heads/" .. base).status == 200 then return fork end
		system.sleep(FORK_MILLISECONDS)
	end
	errors.raise("The fork is created, but not ready yet; try again in a moment.")
end

--- Makes a branch, with another name if there is one already.
---@param api lde.github.Api
---@param git string
---@param wanted string
---@param commit string
---@return string branch
local function createBranch(api, git, wanted, commit)
	local branch, err = wanted, ""
	for attempt = 1, BRANCH_ATTEMPTS do
		const answer = api:send("POST", git .. "/refs", { ref = "refs/heads/" .. branch, sha = commit })
		if not answer.error then return branch end
		err = answer.error or ""
		if not err:lower():find("already exists", 1, true) then break end
		branch = wanted .. "-" .. os.time() .. (attempt > 1 and "-" .. attempt or "")
	end
	errors.raise("Could not create the branch: " .. err)
end

---@param api lde.github.Api
---@param source string # The repository to write to: the same one, or a fork of it.
---@param change lde.github.Change
---@return string url # Of the pull request.
function pullRequests.create(api, source, change)
	const git = "/repos/" .. source .. "/git"
	const base = getSha(api:get(git .. "/ref/heads/" .. change.base, "read the branch '" .. change.base .. "'"), "object")
	const baseTree = getSha(api:get(git .. "/commits/" .. base, "read the last commit"), "tree")
	const blob = getSha(api:post(git .. "/blobs", { content = change.content, encoding = "utf-8" }, "write the file"))
	const tree = getSha(api:post(git .. "/trees", {
		base_tree = baseTree, tree = { { path = change.file, mode = "100644", type = "blob", sha = blob } },
	}, "write the directory"))
	const commit = getSha(api:post(git .. "/commits", {
		message = change.title, tree = tree, parents = { base },
	}, "write the commit"))
	const branch = createBranch(api, git, change.branch, commit)

	const pullRequest = api:post("/repos/" .. change.repository .. "/pulls", {
		title = change.title,
		head = source == change.repository and branch or (source:match("^[^/]+") or "") .. ":" .. branch,
		base = change.base,
		body = change.body,
	}, "open the pull request")
	return json.asString(pullRequest.html_url) or "#" .. tostring(pullRequest.number)
end

return pullRequests

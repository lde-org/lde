--- A tree for `lde --tree` with a registry of its own, so that no test needs a network.
const fs = require("fs")
const env = require("env")
const path = require("path")
const process = require("process")
const project = require("tests.lib.project")

const registry = {}

-- The tree of a test has no compiler, and would download one.
if jit.os == "Windows" then env.set("SEA_CC", require("lde-core.native.compiler").find()) end

---@param dir string
---@param args string[]
---@return string output
local function git(dir, args)
	const code, output, err = process.exec("git", {
		"-c", "user.name=t", "-c", "user.email=t@t", "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=master", unpack(args),
	}, { cwd = dir })
	assert(code == 0, err)
	return ((output or ""):gsub("%s+$", ""))
end

--- Commits all files of a directory, and makes a repository of it if it is none.
---@param dir string
---@return string commit
function registry.commit(dir)
	if not fs.exists(path.join(dir, ".git")) then git(dir, { "init", "-q" }) end
	git(dir, { "add", "-A" })
	git(dir, { "commit", "-q", "--allow-empty", "-m", "change" })
	return git(dir, { "rev-parse", "HEAD" })
end

---@return string tree
function registry.path() return path.join(env.tmpdir(), "tree") end

--- Publishes a package.
---@param name string
---@param dir string # A repository.
---@param versions table<string, string> # To commits.
function registry.publish(name, dir, versions)
	const url = "file://" .. (dir:sub(1, 1) == "/" and "" or "/") .. dir:gsub("\\", "/")
	project.write("tree", { ["registry/packages/" .. name .. ".json"] = {
		name = name, git = url, branch = "master", versions = versions, description = "about " .. name,
	} })
end

return registry

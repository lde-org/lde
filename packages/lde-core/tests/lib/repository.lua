--- Git repositories for tests.
const fs = require("fs")
const path = require("path")
const process = require("process")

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
return function(dir)
	if not fs.exists(path.join(dir, ".git")) then git(dir, { "init", "-q" }) end
	git(dir, { "add", "-A" })
	git(dir, { "commit", "-q", "--allow-empty", "-m", "change" })
	return git(dir, { "rev-parse", "HEAD" })
end

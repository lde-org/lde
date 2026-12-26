const path = require("path")

const archive = require("lde-core.fetch.archive")
const git = require("lde-core.fetch.git")

--- Where the source of a dependency is.
---@param package lde.Package # That has the dependency.
---@param alias string
---@param info lde.Dependency
---@return string? dir
---@return string? err
local function locate(package, alias, info)
	if info.git then
		if not info.commit then return nil, "no commit pinned for '" .. alias .. "'" end
		return git.getGitRepoDir(alias, info.commit)
	elseif info.path then
		return path.normalize(path.join(package:getDir(), info.path))
	elseif info.archive then
		return (archive.getOrInitArchive(info.archive))
	end
	return nil, "it was not installed yet"
end

return locate

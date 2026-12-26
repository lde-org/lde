const rocked = require("rocked")

const gitCache = require("lde-core.global.git")

--- Adds what a rockspec depends on, as entries of an lde.json.
---@param deps table<string, lde.Package.Config.Dependency>
---@param depStrs string[]
local function addRockspecDependencies(deps, depStrs)
	for _, depStr in ipairs(depStrs) do
		local gitUrl = rocked.gitDependency(depStr)
		if gitUrl then
			gitUrl = gitCache.normalizeGitUrl(gitUrl)
			deps[gitCache.repoNameFromUrl(gitUrl)] = { git = gitUrl }
		else
			local name, version = rocked.parseDependency(depStr)
			if name and name ~= "lua" and name ~= "luajit" then
				deps[name] = { luarocks = name, version = version }
			end
		end
	end
end

return addRockspecDependencies

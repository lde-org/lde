const rocked = require("rocked")

const gitUrl = require("lde-core.fetch.git-url")

--- Adds what a rockspec depends on, as entries of an lde.json.
---@param deps table<string, lde.Dependency>
---@param depStrs string[]
local function addRockspecDependencies(deps, depStrs)
	for _, depStr in ipairs(depStrs) do
		const repository = rocked.gitDependency(depStr)
		if repository then
			const url = gitUrl.normalizeGitUrl(repository)
			deps[gitUrl.repoNameFromUrl(url)] = { git = url }
		else
			local name, version = rocked.parseDependency(depStr)
			if name and name ~= "lua" and name ~= "luajit" then
				deps[name:match("[^/]+$") or name] = { luarocks = name, version = version }
			end
		end
	end
end

return addRockspecDependencies

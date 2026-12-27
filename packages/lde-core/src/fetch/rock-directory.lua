--- Where in a git repository a rock is built, by the rules of LuaRocks. It clones "https://host/name.git" to "name", and
--- `source.dir` of a rockspec is seen from beside that clone.
const fs = require("fs")
const path = require("path")

const cache = require("lde-core.fetch.cache")
const errors = require("lde-core.base.error")

--- For LuaRocks, the URL of a repository like lodash.lua is one of a single file, which has no directory. So it stays
--- beside the clone, and rockspecs were written for that. Since format 3.0, it no longer does.
---@param spec rocked.raw.Output
---@return boolean
local function isBesideClone(spec)
	const source = spec.source
	if source.dir then return source.dir:gsub("/+$", "") == "." end
	const major = tonumber((spec.rockspec_format or "1.0"):match("^%d+")) or 1
	return major < 3 and (source.url:find("%.lua$") or source.url:find("%.c$")) ~= nil
end

--- Whether the files are where the rockspec says if it is built in the repository itself.
---@param repository string
---@param spec rocked.raw.Output
---@return boolean
local function hasModules(repository, spec)
	for _, module in pairs(spec.build?.modules or {}) do
		const sources = type(module) == "table" and (module.sources or module) or module
		const file = type(sources) == "table" and sources[1] or sources
		if type(file) == "string" and fs.exists(path.join(repository, file)) then return true end
	end
	return false
end

---@param repository string # Where it was cloned to.
---@param spec rocked.raw.Output
---@return string
return function(repository, spec)
	const name = path.basename((spec.source.url:gsub("/+$", ""))):gsub("%.git$", "")
	if isBesideClone(spec) then
		if hasModules(repository, spec) then return repository end
		-- A copy, and no link: a build may write there.
		const parent = repository .. ".parent"
		const isDone, err = cache.isComplete(parent) or cache.create(parent, |staged| -> fs.copy(repository, path.join(staged, name)))
		if not isDone then errors.raise("Failed to copy " .. repository .. ": " .. (err or "unknown error")) end
		return parent
	end
	const dir = (spec.source.dir or ""):gsub("^%./", ""):gsub("/+$", "")
	if dir:sub(1, #name + 1) ~= name .. "/" or dir:find("..", 1, true) then return repository end
	const below = path.join(repository, dir:sub(#name + 2))
	return fs.isdir(below) and below or repository
end

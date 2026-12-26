--- Where lde keeps things.
const env = require("env")
const fs = require("fs")
const path = require("path")

const dirs = {}

--- As a part of a file name.
---@param text string?
---@return string
function dirs.sanitize(text)
	return text and (text:gsub("[^%w_%-]", "_")) or ""
end

local override ---@type string?

--- What --tree says: tools, caches and settings are there instead.
---@param dir string?
function dirs.setDir(dir)
	override = dir
end

---@return string
function dirs.getDir()
	return override or dirs.getUserDir()
end

--- What does not depend on --tree: the lists of LuaRocks, say, which are the same for all trees.
---@return string
function dirs.getUserDir()
	const own = env.var("LDE_HOME")
	if own and own ~= "" then return own end
	for _, variable in ipairs({ "HOME", "USERPROFILE" }) do
		const home = env.var(variable)
		if home and home ~= "" then return path.join(home, ".lde") end
	end
	return ".lde"
end

function dirs.getConfigPath() return path.join(dirs.getDir(), "config.json") end

function dirs.getCacheDir() return path.join(dirs.getDir(), "cache") end

function dirs.getGitCacheDir() return path.join(dirs.getDir(), "git") end

--- Not `tar` as before 0.12: rocks were built in there, and what was left of that would be used again. The archives are
--- still there, so nothing is downloaded twice.
function dirs.getTarCacheDir() return path.join(dirs.getDir(), "sources") end

function dirs.getRockspecCacheDir() return path.join(dirs.getDir(), "rockspecs") end

function dirs.getToolsDir() return path.join(dirs.getDir(), "tools") end

--- Packages which were built from their build.lua, see `build.shared`.
function dirs.getBuildsDir() return path.join(dirs.getCacheDir(), "builds") end

--- Whether a directory is one of those that all projects use. What is in these never changes.
---@param dir string
---@return boolean
function dirs.isShared(dir)
	for _, root in ipairs({ dirs.getGitCacheDir(), dirs.getTarCacheDir(), dirs.getBuildsDir() }) do
		if dir:sub(1, #root + 1) == root .. path.separator then return true end
	end
	return false
end

--- The compiler for Windows.
function dirs.getMingwDir() return path.join(dirs.getDir(), "mingw") end

--- The compiler for the web.
function dirs.getWasmDir() return path.join(dirs.getDir(), "wasm") end

--- Makes the directories which others expect to be there.
function dirs.createAll()
	for _, dir in ipairs({ dirs.getGitCacheDir(), dirs.getTarCacheDir(), dirs.getRockspecCacheDir(), dirs.getToolsDir() }) do
		if not fs.exists(dir) then fs.mkdirAll(dir) end
	end
end

return dirs

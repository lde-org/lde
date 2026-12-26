--- Global lde directory layout and user-level paths.

const fs = require("fs")
local path = require("path")
const util = require("util")

local M = {}

function M.sanitize(s)
	if not s then return "" end
	return (string.gsub(s, "[^%w_%-]", "_"))
end

---@type string?
local dirOverride = nil

---@param dir string?
function M.setDir(dir)
	dirOverride = dir
end

--- The lde dir in use: the --tree override when one was passed, otherwise the
--- user dir (see getUserDir). Defaulting to getUserDir keeps every cache and
--- tool under one home while --tree still redirects the whole tree elsewhere.
function M.getDir()
	if dirOverride then return dirOverride end
	return M.getUserDir()
end

--- The user-level lde directory, independent of any --tree override. Set via
--- the LDE_HOME env var when present (its value is the lde dir itself),
--- otherwise ~/.lde (see util.ldeHome). Global registry metadata (the luarocks
--- manifest, the resolved-URL cache) lives here so per-tree installs share it
--- instead of re-downloading per tree.
function M.getUserDir()
	return util.ldeHome()
end

function M.getConfigPath()
	return path.join(M.getDir(), "config.json")
end

function M.getCacheDir()
	return path.join(M.getDir(), "cache")
end

function M.getGitCacheDir()
	return path.join(M.getDir(), "git")
end

function M.getTarCacheDir()
	return path.join(M.getDir(), "tar")
end

function M.getRockspecCacheDir()
	return path.join(M.getDir(), "rockspecs")
end

function M.getToolsDir()
	return path.join(M.getDir(), "tools")
end

function M.getMingwDir()
	return path.join(M.getDir(), "mingw")
end

--- The clang which compiles C code for the web.
function M.getWasmDir()
	return path.join(M.getDir(), "wasm")
end

--- Makes the directories which others expect to be there. LDE_HOME or --tree may name a path whose
--- parents are missing, too.
function M.createAll()
	for _, dir in ipairs({ M.getGitCacheDir(), M.getTarCacheDir(), M.getRockspecCacheDir(), M.getToolsDir() }) do
		if not fs.exists(dir) then fs.mkdirAll(dir) end
	end
end

return M

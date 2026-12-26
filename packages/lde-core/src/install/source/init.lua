--- Where a dependency comes from. There is a file for each kind of source, and all of them do the same things.
const errors = require("lde-core.base.error")
const archive = require("lde-core.install.source.archive")
const git = require("lde-core.install.source.git")
const path = require("lde-core.install.source.path")
const registry = require("lde-core.install.source.registry")
const rock = require("lde-core.install.source.rock")

---@class lde.install.File
---@field url string
---@field file string
---@field isOptional boolean? # It goes on without it, only slower.

---@interface lde.install.Source
---@field key string # The same for all entries which mean the same source.
---@field metadata fun(self: Self): lde.install.File? # A small file which says what the package depends on, if it is not here yet.
---@field dependencies fun(self: Self): table<string, lde.Dependency>? # From the metadata. nil if there is none: then only the package knows.
---@field needsCompiler fun(self: Self): boolean # As far as its metadata says so.
---@field isFetched fun(self: Self): boolean # Whether it can be opened.
---@field content fun(self: Self): lde.install.File? # What has to be downloaded for `fetch`, if it is not here yet. A rock may not know that without its metadata.
---@field fetch fun(self: Self, activity: lde.Activity?): boolean?, string? # Unpacks or clones it.
---@field open fun(self: Self): lde.Package?, string?
---@field lock fun(self: Self): lde.Dependency # What a lockfile says about it.
---@field satisfies (fun(self: Self, entry: lde.Dependency): boolean)? # Whether it is also good for another entry, which asks for less.

---@alias lde.install.createSource fun(alias: string, entry: lde.Dependency, baseDir: string): lde.install.Source

--- By the field of the entry which says where the package is.
const KINDS = { ---@type table<string, lde.install.createSource>
	path = path.create, git = git.create, archive = archive.create, luarocks = rock.create, version = registry.create,
}

--- An entry of a lockfile can have several.
const ORDER = { "path", "git", "archive", "luarocks", "version" }

const sources = {}

---@param alias string
---@param entry lde.Dependency
---@param baseDir string # Of the package which has the entry.
---@return lde.install.Source
function sources.create(alias, entry, baseDir)
	-- A lockfile has these for a rock without a .src.rock: its source, and the URL of its rockspec.
	if (entry.git or entry.archive) and entry.rockspec and entry.rockspec:match("^https?://") then
		return rock.createLocked(alias, entry)
	end
	const fields = entry --[[@as table<string, unknown>]]
	for _, kind in ipairs(ORDER) do
		if fields[kind] then return assert(KINDS[kind])(alias, entry, baseDir) end
	end
	errors.raise("Unsupported dependency type for: " .. alias)
end

return sources

--- A package of luarocks.org. Its rockspec says what it depends on, so what that is can be downloaded at the same
--- time as the rock. The rock itself is a .src.rock, or else what the rockspec names as its source.
const fs = require("fs")
const rocked = require("rocked")

const errors = require("lde-core.base.error")
const gitUrl = require("lde-core.fetch.git-url")
const rocks = require("lde-core.fetch.rocks")
const Package = require("lde-core.package")
const addRockspecDependencies = require("lde-core.package.rock-dependencies")
const ArchiveSource = require("lde-core.install.source.archive")
const GitSource = require("lde-core.install.source.git")

--- What is in a directory once it was fetched.
---@interface lde.install.RemoteSource: lde.install.Source
---@field directory fun(self: Self): string

---@class lde.install.RockSource
---@field key string
---@field private name string
---@field private rockspecUrl string?
---@field private srcRock lde.install.ArchiveSource?
---@field private locked lde.Dependency? # Which commit or archive the lockfile says.
---@field private spec rocked.raw.Output?
---@field private declared lde.install.RemoteSource? # The source which the rockspec names.
const RockSource = {}
RockSource.__index = RockSource

---@param name string
---@param rockspecUrl string?
---@param srcUrl string? # Of the .src.rock
---@return lde.install.RockSource
function RockSource.new(name, rockspecUrl, srcUrl)
	return setmetatable({
		key = "luarocks:" .. name,
		name = name,
		rockspecUrl = rockspecUrl,
		srcRock = srcUrl and ArchiveSource.new({ archive = srcUrl }) or nil,
	}, RockSource)
end

---@param alias string
---@param entry lde.Dependency
---@return lde.install.RockSource
function RockSource.create(alias, entry)
	const name = entry.name or assert(entry.luarocks)
	const version, rockspecUrl, srcUrl, err = rocks.resolveBest(name, entry.version)
	if not version then errors.raise("Failed to resolve luarocks dep '" .. alias .. "': " .. (err or "")) end
	const source = RockSource.new(name, rockspecUrl, srcUrl)
	source.key ..= "@" .. version
	return source
end

---@param alias string
---@param entry lde.Dependency # With `rockspec`, and `git` or `archive`.
---@return lde.install.RockSource
function RockSource.createLocked(alias, entry)
	const source = RockSource.new(entry.name or alias, entry.rockspec)
	source.locked = entry
	source.key = (entry.git and GitSource.create(alias, entry) or ArchiveSource.new(entry)).key
	return source
end

---@return lde.install.File?
function RockSource:metadata()
	const url = self.rockspecUrl
	if not url then return nil end
	const file = rocks.rockspecCacheFile(url)
	return not fs.exists(file) and { url = url, file = file } or nil
end

---@private
---@return rocked.raw.Output? # nil if there is no rockspec, or not yet.
function RockSource:readSpec()
	const url = self.rockspecUrl
	if self.spec or not url then return self.spec end
	const file = rocks.rockspecCacheFile(url)
	const text = fs.read(file)
	if not text then return nil end

	const isValid, spec = rocked.parse(text)
	if not isValid then
		-- It may be an error page of the server.
		fs.delete(file)
		errors.raise("Failed to parse rockspec '" .. url .. "': " .. tostring(spec))
	end
	self.spec = spec --[[@as rocked.raw.Output]]
	return self.spec
end

---@return table<string, lde.Dependency>?
function RockSource:dependencies()
	const spec = self:readSpec()
	if not spec then return nil end
	const dependencies = {} ---@type table<string, lde.Dependency>
	addRockspecDependencies(dependencies, spec.dependencies or {})
	addRockspecDependencies(dependencies, spec.build_dependencies or {})
	return dependencies
end

---@private
---@param source rocked.raw.Source
---@return lde.install.RemoteSource
function RockSource:createDeclared(source)
	const locked = self.locked or {}
	-- LuaRocks takes "git://", "git+https://" and all that ends in ".git" for a repository.
	if locked.git or not locked.archive and (source.url:match("^git") or source.url:match("%.git$")) then
		return GitSource.create(self.name, {
			git = locked.git or gitUrl.normalizeGitUrl(source.url),
			commit = locked.commit,
			branch = locked.branch or source.branch or source.tag,
			sha256 = locked.sha256,
		})
	end
	return ArchiveSource.new({ archive = locked.archive or source.url, sha256 = locked.sha256 }, source)
end

---@private
---@return lde.install.RemoteSource? # nil as long as there is no rockspec.
function RockSource:getContent()
	const spec = not self.srcRock and not self.declared and self:readSpec()
	if spec then
		if not spec.source?.url then errors.raise("No source artifact for '" .. self.name .. "'") end
		self.declared = self:createDeclared(spec.source)
	end
	return self.srcRock or self.declared
end

---@return boolean
function RockSource:isFetched()
	const content = self:getContent()
	return content ~= nil and content:isFetched()
end

---@return lde.install.File?
function RockSource:content()
	const content = self:getContent()
	return content and content:content()
end

---@param activity lde.Activity?
---@return boolean? isDone
---@return string? err
function RockSource:fetch(activity)
	const content = self:getContent()
	if not content then return nil, "Missing rockspec for '" .. self.name .. "'" end
	return content:fetch(activity)
end

---@return lde.Package?
---@return string? err
function RockSource:open()
	if self.srcRock then return self.srcRock:open() end
	return Package.openRock(assert(self:getContent()):directory(), self.rockspecUrl)
end

---@return lde.Dependency
function RockSource:lock()
	const entry = assert(self:getContent()):lock()
	if self.srcRock then return entry end
	entry.rockspec = self.rockspecUrl
	entry.branch = nil
	return entry
end

return RockSource

--- A package of luarocks.org. Its rockspec says what it depends on, so what that is can be downloaded at the same
--- time as the rock. The rock itself is a .src.rock, or else what the rockspec names as its source.
const fs = require("fs")
const rocked = require("rocked")
const versions = require("rocked.version")

const errors = require("lde-core.base.error")
const gitUrl = require("lde-core.fetch.git-url")
const provenance = require("lde-core.fetch.provenance")
const rockDirectory = require("lde-core.fetch.rock-directory")
const rocks = require("lde-core.fetch.rocks")
const Package = require("lde-core.package")
const applyPlatforms = require("lde-core.package.rock.platforms")
const backend = require("lde-core.package.rock.backend")
const addRockspecDependencies = require("lde-core.package.rock-dependencies")
const ArchiveSource = require("lde-core.install.source.archive")
const GitSource = require("lde-core.install.source.git")

--- What is in a directory once it was fetched.
---@interface lde.install.RemoteSource: lde.install.Source
---@field directory fun(self: Self): string
---@field getProvenance fun(self: Self): lde.fetch.Provenance

const WITHOUT_COMPILER = { builtin = true, module = true, none = true } ---@type table<string, true>

---@class lde.install.RockSource
---@field key string
---@field private name string
---@field private version string? # If it was chosen here.
---@field private rockspecUrl string?
---@field private srcRock lde.install.ArchiveSource?
---@field private isPrebuilt boolean # Then there is nothing left to build.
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
		isPrebuilt = srcUrl ~= nil and srcUrl:find("%.all%.rock$") ~= nil,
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
	source.version = version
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

---@param entry lde.Dependency
---@return boolean
function RockSource:satisfies(entry)
	const version, wanted = self.version, entry.name or entry.luarocks or ""
	-- "user/name" is the same rock as "name", as far as anybody can tell from here.
	return version ~= nil and wanted:match("[^/]+$") == self.name:match("[^/]+$") and versions.satisfies(version, entry.version or "")
end

---@return lde.install.File?
function RockSource:metadata()
	const url = self.rockspecUrl
	const file = url and rocks.rockspecCacheFile(url)
	if url and file and not self.spec and not fs.exists(file) then return { url = url, file = file } end
	const content = self:getContent()
	return content and content:metadata()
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
	applyPlatforms(self.spec)
	return self.spec
end

---@return table<string, lde.Dependency>?
function RockSource:dependencies()
	const spec = self:readSpec()
	if not spec then return nil end
	const dependencies = {} ---@type table<string, lde.Dependency>
	addRockspecDependencies(dependencies, spec.dependencies or {})
	if self.isPrebuilt then return dependencies end
	addRockspecDependencies(dependencies, spec.build_dependencies or {})
	backend.addTo(dependencies, spec)
	return dependencies
end

---@return boolean
function RockSource:needsCompiler()
	const build = self.spec?.build
	if not build then return false end
	if not WITHOUT_COMPILER[build.type or "builtin"] then return true end
	for _, module in pairs(build.modules or {}) do
		if type(module) ~= "string" or not module:find("%.lua$") then return true end
	end
	return false
end

---@private
---@param source rocked.raw.Source
---@return lde.install.RemoteSource
function RockSource:createDeclared(source)
	const locked = self.locked or {}
	-- LuaRocks takes "git://", "git+https://" and all that ends in ".git" for a repository.
	if locked.git or not locked.archive and (source.url:match("^git") or source.url:match("%.git$")) then
		-- For LuaRocks, "master" is the default branch, whatever that is called by now.
		const named = source.tag or source.branch
		const reference = named ~= "master" and named or nil
		return GitSource.create(self.name, {
			git = locked.git or gitUrl.normalizeGitUrl(source.url),
			commit = locked.commit,
			branch = locked.branch or reference,
			sha256 = locked.sha256,
		}, nil, reference ~= nil and source.tag ~= nil)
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
	const content = assert(self:getContent())
	const spec = content:lock().git and self:readSpec()
	const dir = spec and rockDirectory(content:directory(), spec) or content:directory()
	const source = content:getProvenance()
	source.rockspec = self.rockspecUrl
	provenance.note(dir, source)
	return Package.openRock(dir, self.rockspecUrl)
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

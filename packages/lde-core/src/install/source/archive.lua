--- An archive, which is a package or a .src.rock.
const path = require("path")

const archive = require("lde-core.fetch.archive")
const provenance = require("lde-core.fetch.provenance")
const srcRock = require("lde-core.fetch.src-rock")
const Package = require("lde-core.package")

---@class lde.install.ArchiveSource
---@field key string
---@field private entry lde.Dependency
---@field private artifact lde.fetch.Artifact
---@field private rockSource rocked.raw.Source?
const ArchiveSource = {}
ArchiveSource.__index = ArchiveSource

---@param entry lde.Dependency
---@param rockSource rocked.raw.Source? # What a rockspec says about the archive.
---@return lde.install.ArchiveSource
function ArchiveSource.new(entry, rockSource)
	const url = assert(entry.archive)
	return setmetatable({
		key = "archive:" .. url .. "@" .. (entry.sha256 or ""),
		entry = entry,
		artifact = archive.artifact(url, { sha256 = entry.sha256, md5 = rockSource?.md5 }),
		rockSource = rockSource,
	}, ArchiveSource)
end

---@param _ string
---@param entry lde.Dependency
---@return lde.install.ArchiveSource
function ArchiveSource.create(_, entry) return ArchiveSource.new(entry) end

---@return string
function ArchiveSource:directory()
	const source = self.rockSource
	-- Without another name, LuaRocks takes the directory which is called like the archive.
	const named = path.basename(self.artifact.url):gsub("%.%w+$", ""):gsub("%.tar$", "")
	return archive.sourceDirFor(self.artifact.dir, source and (source.dir or named) or nil, source?.file)
end

function ArchiveSource:metadata() return nil end

function ArchiveSource:dependencies() return nil end

function ArchiveSource:needsCompiler() return false end

---@return boolean
function ArchiveSource:isFetched() return self.artifact:isFetched() end

---@return lde.install.File?
function ArchiveSource:content()
	const artifact = self.artifact
	return not artifact:isFetched() and not artifact:isDownloaded() and artifact or nil
end

---@param activity lde.Activity?
---@return boolean? isDone
---@return string? err
function ArchiveSource:fetch(activity) return self.artifact:fetch(activity) end

---@return lde.fetch.Provenance
function ArchiveSource:getProvenance()
	return { archive = self.artifact.url, sha256 = self.entry.sha256, file = self.artifact.file }
end

---@return lde.Package?
---@return string? err
function ArchiveSource:open()
	provenance.note(self.artifact.dir, self:getProvenance())
	const rockspec = self.entry.rockspec
	if not self.artifact.url:match("%.%a+%.rock$") then return Package.open(self:directory(), rockspec) end
	if rockspec then return Package.open(self.artifact.dir, rockspec) end

	const dir, spec, err = srcRock.materialize(self.artifact.dir)
	if not dir then return nil, err end
	return Package.openRock(dir, spec, true)
end

---@return lde.Dependency
function ArchiveSource:lock()
	return { archive = self.entry.archive, sha256 = self.entry.sha256, rockspec = self.entry.rockspec }
end

return ArchiveSource

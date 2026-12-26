--- Archives of packages: what a dependency, the registry or a rockspec names by its URL.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")
const provenance = require("lde-core.fetch.provenance")
const dirs = require("lde-core.home.dirs")
const Artifact = require("lde-core.fetch.artifact")

const archive = {}

--- One with a checksum has a directory of its own. The other one may hold what somebody else downloaded
--- without a look at the checksum.
---@param url string
---@param sha256 string?
---@return string
function archive.getArchiveDir(url, sha256)
	const name = dirs.sanitize(url) .. (sha256 and "-" .. sha256:lower():sub(1, 16) or "")
	return path.join(dirs.getTarCacheDir(), name)
end

---@param url string
---@param checksums lde.fetch.Checksums?
---@return lde.fetch.Artifact
function archive.artifact(url, checksums)
	return Artifact.new(url, archive.getArchiveDir(url, checksums?.sha256), false, checksums or {})
end

--- The directory of an unpacked archive where the source is, by the rules of LuaRocks: the one the rockspec
--- names, else the only one there is, else the archive itself.
---@param dir string
---@param declaredDir string? # `source.dir` of a rockspec.
---@param declaredFile string? # `source.file` of a rockspec.
---@return string
function archive.sourceDirFor(dir, declaredDir, declaredFile)
	if declaredDir and declaredDir ~= "" then
		const declared = path.join(dir, declaredDir)
		if fs.isdir(declared) then return declared end
	end
	const isSingleFile = declaredFile and (declaredFile:match("%.lua$") or declaredFile:match("%.c$"))
	if isSingleFile and fs.isfile(path.join(dir, declaredFile)) then return dir end

	local onlyDir ---@type string?
	for entry in fs.readdir(dir) or function() end do
		if entry.name == "__MACOSX" then
			-- What Finder adds to a zip.
		elseif entry.type == "dir" then
			if onlyDir then return dir end
			onlyDir = entry.name
		elseif entry.name == "lde.json" or entry.name == "lpm.json" or entry.name:match("%.rockspec$") then
			-- The archive is the package itself, and the directory in it is its src.
			return dir
		end
	end
	return onlyDir and path.join(dir, onlyDir) or dir
end

--- Downloads and unpacks an archive, unless that was done before.
---@param url string
---@param isOffline boolean?
---@param source rocked.raw.Source? # Of a rockspec.
---@param sha256 string?
---@return string archiveDir
---@return string sourceDir
function archive.getOrInitArchive(url, isOffline, source, sha256)
	const artifact = archive.artifact(url, { md5 = source?.md5, sha256 = sha256 })
	provenance.note(artifact.dir, { archive = url, sha256 = sha256, file = artifact.file })
	if not artifact:isFetched() then
		if isOffline and not artifact:isDownloaded() then
			errors.raise("offline: archive is not cached locally (run once online to cache it): " .. url)
		end
		const name = path.basename(url)
		const activity = progress.start(name, { info = "downloading" })
		const isDone, err = artifact:fetch(activity)
		activity:finish(isDone and "Downloaded " .. name or nil)
		if not isDone then errors.raise(err) end
	end
	return artifact.dir, archive.sourceDirFor(artifact.dir, source?.dir, source?.file)
end

return archive

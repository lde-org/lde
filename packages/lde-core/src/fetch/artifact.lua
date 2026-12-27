--- A file of a server which is unpacked to a directory of the cache: an archive, a rock, or what a host of git
--- repositories makes of a commit.
const fs = require("fs")
const path = require("path")

const md5 = require("util.md5")
const sha256 = require("util.sha256")

const dirs = require("lde-core.home.dirs")
const cache = require("lde-core.fetch.cache")
const download = require("lde-core.fetch.download")
const unpack = require("lde-core.fetch.unpack")

---@class lde.fetch.Checksums
---@field md5 string?
---@field sha256 string?

---@class lde.fetch.Artifact
---@field url string
---@field file string # Where it is downloaded to. This is kept, as all trees of a user share it.
---@field dir string
---@field private isStripped boolean
---@field complete (fun(dir: string): string?)? # Adds what is not in the archive, before the directory is used. Returns an error.
---@field private checksums lde.fetch.Checksums
const Artifact = {}
Artifact.__index = Artifact

---@param url string
---@param dir string
---@param isStripped boolean # Without the directory that everything in the archive is in.
---@param checksums lde.fetch.Checksums
---@return lde.fetch.Artifact
function Artifact.new(url, dir, isStripped, checksums)
	return setmetatable({
		url = url,
		file = path.join(dirs.getUserDir(), "archives", path.basename(dir) .. ".archive"),
		dir = dir,
		isStripped = isStripped,
		checksums = checksums,
	}, Artifact)
end

---@return boolean
function Artifact:isFetched() return cache.isComplete(self.dir) end

---@return boolean
function Artifact:isDownloaded() return fs.exists(self.file) end

---@private
---@param content string
---@return string? err
function Artifact:check(content)
	const expectedMd5, expectedSha256 = self.checksums.md5, self.checksums.sha256
	if expectedMd5 and expectedMd5 ~= "" and md5.sumhexa(content) ~= expectedMd5:lower() then
		return "MD5 check for " .. self.url .. " has failed."
	end
	if expectedSha256 and sha256.sumhexa(content) ~= expectedSha256:lower() then
		return "SHA-256 check for " .. self.url .. " has failed; the source changed after it was published."
	end
	return nil
end

--- The source of a rock may be one file and no archive, as LuaRocks has it.
---@param url string
---@return string? name
local function getSingleFile(url)
	const name = url:gsub("[?#].*$", ""):match("[^/]+$") or ""
	return (name:find("%.lua$") or name:find("%.c$")) and name or nil
end

---@private
---@return string? err
function Artifact:unpack()
	const content = fs.read(self.file)
	if not content then return "Failed to read " .. self.file end
	local err = self:check(content)
	if not err then
		const isStripped, single = self.isStripped, getSingleFile(self.url)
		local isDone
		isDone, err = cache.create(self.dir, function(staged)
			if single then
				if not fs.write(path.join(staged, single), content) then return nil, "failed to write " .. single end
			else
				const isUnpacked, unpackError = unpack(content, staged, isStripped)
				if not isUnpacked then return nil, unpackError end
			end
			const failure = self.complete and self.complete(staged)
			return failure == nil, failure
		end)
		if isDone then return nil end
		err = "Failed to extract " .. self.url .. ": " .. (err or "unknown error")
	end
	-- It would fail the next time, too.
	fs.delete(self.file)
	return err
end

--- Does what is left to do: downloads it, checks it, unpacks it.
---@param activity lde.Activity?
---@return boolean? isDone
---@return string? err
function Artifact:fetch(activity)
	if self:isFetched() then return true end
	if not self:isDownloaded() then
		const isDone, err = download.file(self.url, self.file, activity and activity:onDownload())
		if not isDone then return nil, "Failed to download " .. self.url .. ": " .. (err or "unknown error") end
	end
	const err = self:unpack()
	return err == nil, err
end

return Artifact

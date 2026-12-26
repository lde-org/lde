--- Opens packages of luarocks.org.
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")
const util = require("util")
const sleep = require("util.system").sleep

const archiveCache = require("lde-core.global.archive")
const client = require("lde-core.rocks.client")
const dirs = require("lde-core.global.dirs")
const gitCache = require("lde-core.global.git")
const Package = require("lde-core.package")
const unpacked = require("lde-core.rocks.unpacked")

const curl = util.lazy(|| -> require("curl-sys"))

const rocks = {}

---@param name string # Used for error messages and git cache key
---@param url string # Rockspec URL
---@param branch string?
---@param commit string?
---@param isOffline boolean?
---@return lde.Package?, lde.Lockfile.Dependency?, string?
function rocks.openRockspecUrl(name, url, branch, commit, isOffline)
	local rockspecCacheFile = client.rockspecCacheFile(url)
	local content
	if fs.exists(rockspecCacheFile) then
		content = fs.read(rockspecCacheFile)
	end
	if not content then
		if isOffline then
			return nil, nil, "offline: rockspec for '" .. name .. "' is not cached (run once online to cache it)"
		end
		local res, fetchErr = curl().get(url)
		if not res then
			return nil, nil, "Failed to fetch rockspec: " .. (fetchErr or "")
		end

		content = res.body
		fs.write(rockspecCacheFile, content)
	end

	local ok, spec = rocked.parse(content)
	if not ok then
		return nil, nil, "Failed to parse rockspec: " .. tostring(spec)
	end ---@cast spec rocked.raw.Output

	local sourceUrl = spec.source.url
	local sourceTag = spec.source.tag or spec.source.branch

	---@type string, lde.Lockfile.Dependency
	local dir, lockEntry
	if sourceUrl:match("^git") then
		sourceUrl = gitCache.normalizeGitUrl(sourceUrl)
		dir, commit = gitCache.getOrInitGitRepo(name, sourceUrl, branch or sourceTag, commit, isOffline)
		lockEntry = { git = sourceUrl, commit = commit, rockspec = url }
	elseif sourceUrl:match("^https?://") then
		-- The package lives in the archive's source directory (source.dir, or the
		-- single top-level directory), not at the extraction root.
		---@type string?
		local sourceDir
		dir, sourceDir = archiveCache.getOrInitArchive(sourceUrl, isOffline, spec.source)
		dir = sourceDir
		lockEntry = { archive = sourceUrl, rockspec = url }
	else
		return nil, nil, "Unsupported source for '" .. name .. "': " .. sourceUrl
	end

	local pkg, err = Package.openRockspec(dir, url)
	return pkg, lockEntry, err
end

---@param archiveDir string
---@param url string
---@return lde.Package?, string?
function rocks.openSrcRock(archiveDir, url)
	local srcDir, rockspecPath, err = unpacked.materialize(archiveDir)
	if not srcDir then
		return nil, (err or "unknown error") .. " for '" .. (url or "?") .. "'"
	end
	return Package.openRockspec(srcDir, rockspecPath)
end

--- Scans the tar cache (dirs named <name>-<version>-<revision>.src.rock) for when the URL cache can't resolve; the boundary check keeps `cjson` from matching `lua-cjson`.
---@param name string
local function findCachedSrcRock(name)
	local iter = fs.readdir(dirs.getTarCacheDir())
	if not iter then return nil end
	for entry in iter do
		if entry.type == "dir" then
			const start = entry.name:find(name .. "-", 1, true)
			if start and start > 1 and not entry.name:sub(start - 1, start - 1):match("[%w%-]") then
				return path.join(dirs.getTarCacheDir(), entry.name)
			end
		end
	end
	return nil
end

---@param name string
---@param version string?
---@param isOffline boolean?
---@return lde.Package?, lde.Lockfile.Dependency?, string?
function rocks.open(name, version, isOffline)
	local url, arch, uerr = client.resolveSource(name, version, isOffline)
	if not url then
		-- Offline URL-cache miss: the archive may still be in the tar cache.
		if isOffline then
			local dir = findCachedSrcRock(name)
			if dir then
				local pkg, err = rocks.openSrcRock(dir, name)
				if not pkg then
					return nil, nil, "Failed to load src rock '" .. name .. "': " .. (err or "")
				end
				---@type lde.Lockfile.ArchiveDependency
				local lockEntry = { archive = dir }
				return pkg, lockEntry
			end
		end
		return nil, nil, uerr or ("offline: '" .. name .. "' is not cached (run once online to cache it)")
	end

	if arch == "src" then
		local archiveDir = archiveCache.getOrInitArchive(url --[[@as string]], isOffline)
		-- .src.rock extracts with the rockspec at root; source is a subdir or the nested archive.
		-- A src rock without its rockspec is not a valid cache entry: a killed run, or
		-- a directory another process retired between the extraction and this scan,
		-- leaves one behind. Drop it and materialize again, a few times: parallel
		-- shards resolve the same compiler at once, so the window can recur.
		local pkg, err
		for attempt = 1, 3 do
			pkg, err = rocks.openSrcRock(archiveDir --[[@as string]], url --[[@as string]])
			if pkg or isOffline then break end
			unpacked.retire(archiveDir --[[@as string]])
			sleep(50 * attempt)
			archiveDir = archiveCache.getOrInitArchive(url --[[@as string]], isOffline)
		end
		if not pkg then
			return nil, nil, "Failed to load src rock '" .. name .. "': " .. (err or "")
		end

		---@type lde.Lockfile.ArchiveDependency
		const lockEntry = { archive = url } --[[@as lde.Lockfile.ArchiveDependency]]
		return pkg, lockEntry
	end

	return rocks.openRockspecUrl(name, url --[[@as string]], nil, nil, isOffline)
end

return rocks

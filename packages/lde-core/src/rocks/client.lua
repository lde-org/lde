--- Asks luarocks.org which rocks and versions there are. What it learns is kept in the user's lde directory.
const ansi = require("ansi")
const fs = require("fs")
const json = require("json")
const luarocks = require("luarocks")
const path = require("path")
const util = require("util")

const dirs = require("lde-core.global.dirs")
const safeJson = require("lde-core.util.json")
const verbosity = require("lde-core.verbosity")

const curl = util.lazy(|| -> require("curl-sys"))
const Archive = util.lazy(|| -> require("archive"))

const client = {}

-- luarocks.org's per-Lua-version manifests already exclude incompatible versions, so no per-candidate engine checks are needed; LuaJIT is Lua 5.1.
const MANIFEST_URL = "https://luarocks.org/manifest-5.1.zip"
const MANIFEST_ENTRY = assert(MANIFEST_URL:match("([^/]+)%.zip$"), "manifest URL has no file name")
const MANIFEST_TTL = 60 * 60 * 24

--- The manifest and URL cache are a rocks resolution's only inputs; both paths
--- are owned here so install receipts and cache freshness cannot drift from them.
local function manifestPath()
	return path.join(dirs.getUserDir(), "luarocks-manifest.raw")
end

local function urlCachePath()
	return path.join(dirs.getUserDir(), "luarocks-url-cache-5.1.json")
end

--- Receipts compare this stamp instead of the two raw mtimes: it carries the
--- paths too, so renaming or moving either file invalidates old receipts even
--- when both stats are missing (the URL cache may legitimately not exist yet).
function client.getResolutionStamp()
	const cacheFile = urlCachePath()
	const manifestFile = manifestPath()
	local cacheStat = fs.stat(cacheFile)
	local manifestStat = fs.stat(manifestFile)
	-- modifyTime is int64 cdata; normalize so the stamp survives json round-trips.
	local cacheMtime = cacheStat and tonumber(cacheStat.modifyTime) or 0
	local manifestMtime = manifestStat and tonumber(manifestStat.modifyTime) or 0
	return string.format("%s\n%d\n%s\n%d", cacheFile, cacheMtime, manifestFile, manifestMtime)
end

---@type luarocks.Manifest?
local cachedManifest

---@return luarocks.Manifest?, string?
function client.getManifest()
	if cachedManifest then return cachedManifest end

	-- User-level (not per-tree) so --tree installs share one manifest instead of re-downloading.
	local cacheFile = manifestPath()

	const stat = fs.stat(cacheFile)
	if stat and (os.time() - stat.modifyTime) < MANIFEST_TTL then
		local raw = fs.read(cacheFile)
		if raw then
			cachedManifest = luarocks.Manifest.new(raw)
			return cachedManifest
		end
	end

	const p = verbosity.isVerbose ? ansi.progress("Fetching luarocks manifest") : nil

	-- The 4.2MB raw manifest is served as a ~130KB zip; download and decode it in memory.
	local res, err = curl().get(MANIFEST_URL)
	if not res then
		if p then p:fail() end
		return nil, "Failed to fetch manifest: " .. (err or "")
	end

	local raw, rerr = Archive().new(res.body):read(MANIFEST_ENTRY)
	if not raw then
		if p then p:fail() end
		return nil, "Failed to read manifest from zip: " .. (rerr or "")
	end

	fs.mkdirAll(dirs.getUserDir())
	fs.write(cacheFile, raw)
	cachedManifest = luarocks.Manifest.new(raw)
	if p then p:done() end
	return cachedManifest
end

--- Resolved-rockspec-URL cache (name -> url), persisted alongside the manifest; entries survive manifest refreshes, only the unversioned fast path is skipped while stale.
---@type table<string, any>?
local urlCache

---@type boolean? # whether the loaded entries are fresh enough for the
--- unversioned fast path: entries older than the manifest may pin versions
--- that are no longer the newest, so they are re-resolved when online
local isCacheFresh

---@param isOffline boolean? # isOffline: trust the persisted cache even if it's
--- older than the manifest (the manifest can't be refreshed without network)
local function loadUrlCache(isOffline)
	if urlCache then return urlCache end
	local cachePath = urlCachePath()
	local manifestFile = manifestPath()
	local cstat = fs.stat(cachePath)
	local mstat = fs.stat(manifestFile)
	-- Persisted entries are always loaded though the fast path is skipped: saveUrlCache rewrites from memory, so dropping them would lose cached URLs permanently.
	isCacheFresh = isOffline or not (cstat and mstat and cstat.modifyTime < mstat.modifyTime)
	urlCache = {}
	if cstat then
		local raw = fs.read(cachePath)
		if raw then
			local ok, decoded = pcall(json.decode, raw)
			if ok then
				local object = safeJson.asObject(decoded)
				if object then urlCache = object end
			end
		end
	end
	return urlCache
end

local function saveUrlCache()
	if urlCache then
		-- Fresh copy: the json decoder's per-table key-order metadata makes encode() silently drop keys added after decode.
		const fresh = {}
		for k, v in pairs(urlCache) do fresh[k] = v end
		fs.write(urlCachePath(), json.encode(fresh))
	end
end

--- Single depth-tracking scan of the manifest: string patterns over the 4.2MB block cost ~250ms, this reads each package key in ~8ms.
---@param raw string
---@return string[]
local function collectManifestNames(raw)
	local names, seen = {}, {}
	local depth = 0
	local i, n = 1, #raw

	---@param b integer?
	local function isWordByte(b)
		return b ~= nil and ((b >= 48 and b <= 57) or (b >= 65 and b <= 90)
			or (b >= 97 and b <= 122) or b == 46 or b == 45 or b == 95)
	end

	while i <= n do
		local c = raw:byte(i)
		if c == 123 then
			depth = depth + 1
			i += 1
		elseif c == 125 then
			depth = depth - 1
			i += 1
		elseif depth == 1 and (c == 91 or (c >= 97 and c <= 122) or c == 95) then
			if c == 91 then
				const close = raw:find('"] = {', i, true)
				if not close then break end
				local name = raw:sub(i + 2, close - 1)
				i = close + 1
				if not seen[name] and name:find("^[%w%.%-_]+$") then
					seen[name] = true
					names[#names + 1] = name
				end
			else
				local s = i
				while i <= n and isWordByte(raw:byte(i)) do i = i + 1 end
				local name = raw:sub(s, i - 1)
				while i <= n and (raw:byte(i) == 32 or raw:byte(i) == 9) do i = i + 1 end
				if raw:byte(i) == 61 then
					i = i + 1
					while i <= n and (raw:byte(i) == 32 or raw:byte(i) == 9) do i = i + 1 end
					if raw:byte(i) == 123 and not seen[name] then
						seen[name] = true
						names[#names + 1] = name
					end
				end
			end
		else
			i += 1
		end
	end
	return names
end

--- Names come from a cache rebuilt when the manifest changes; searching then filters ~5k names with memchr instead of re-parsing 4.2MB.
function client.getManifestNames()
	local userDir = dirs.getUserDir()
	local manifestFile = manifestPath()
	local cachePath = path.join(userDir, "luarocks-names-5.1.json")
	local mstat = fs.stat(manifestFile)
	local cstat = fs.stat(cachePath)
	-- Strictly newer: same-second writes must not be mistaken for a fresh cache.
	if mstat and cstat and cstat.modifyTime > mstat.modifyTime then
		local raw = fs.read(cachePath)
		if raw then
			local ok, decoded = pcall(json.decode, raw)
			if ok and type(decoded) == "table" then return decoded end
		end
	end

	local content = fs.read(manifestFile)
	const names = content ? collectManifestNames(content) : {}
	fs.mkdirAll(userDir)
	fs.write(cachePath, json.encode(names))
	return names
end

--- Source URL + arch without downloading; offline consults only the URL cache and errors on a miss instead of fetching the manifest.
---@param name string
---@param version string?
---@param isOffline boolean?
---@return string? url
---@return "src"|"rockspec"|nil arch
---@return string? err
function client.resolveSource(name, version, isOffline)
	local cache = loadUrlCache(isOffline)
	const cacheKey = name .. (version and ("@" .. version) or "")
	local cachedEntry = ((not version) and isCacheFresh) ? cache[cacheKey] : nil

	local url, arch
	if cachedEntry then
		url = type(cachedEntry) == "table" and cachedEntry.url or cachedEntry
		arch = type(cachedEntry) == "table" and cachedEntry.arch or "rockspec"
	elseif isOffline then
		return nil, nil, "offline: '" .. name .. "' is not cached (run once online to cache it)"
	else
		local manifest, err = client.getManifest()
		if not manifest then return nil, nil, err end

		local uerr
		url, arch, uerr = luarocks.getUrl(manifest, name, version)
		if not url then return nil, nil, uerr end ---@cast url string

		if not version then
			cache[cacheKey] = { url = url, arch = arch }
			saveUrlCache()
		end
	end

	---@cast url string?
	---@cast arch "src"|"rockspec"|nil
	return url, arch
end

--- Best version with rockspec/src URLs; the Lua-version-filtered manifest makes every listed version engine-compatible, so the newest satisfying the constraint is picked with no per-candidate fetches.
---@param name string
---@param constraint string?
---@return string? version
---@return string? rockspecUrl
---@return string? srcUrl
---@return string? err
function client.resolveBest(name, constraint)
	-- "@latest" must re-check the manifest: the cache pins whatever was latest when recorded.
	const isLatest = constraint == "latest"
	if isLatest then constraint = nil end

	local cache = loadUrlCache()
	local cachedEntry = ((not constraint) and not isLatest and isCacheFresh) ? cache[name] : nil
	if cachedEntry then
		local url = type(cachedEntry) == "table" and cachedEntry.url or cachedEntry ---@cast url string
		local arch = type(cachedEntry) == "table" and cachedEntry.arch or "rockspec"
		const suffix = arch == "src" ? "%.src%.rock$" : "%.rockspec$"
		local version = url:match("^.*/" .. name:gsub("([%-%.%+%*%?%[%]%^%$%(%)%%])", "%%%1") .. "%-([^/]+)" .. suffix)
		if version then
			local rockspecUrl = url:gsub("%.src%.rock$", ".rockspec")
			if arch == "src" then
				return version, rockspecUrl, url
			end
			return version, url, nil
		end ---@cast version string
	end

	local manifest, err = client.getManifest()
	if not manifest then return nil, nil, nil, err end

	const candidates = luarocks.listBest(manifest, name, constraint)
	local c = candidates[1]
	if not c then
		return nil, nil, nil, "No version of '" .. name .. "'" ..
			(constraint and (" satisfies: " .. constraint) or " found")
	end

	if not constraint then
		cache[name] = { url = c.srcUrl or c.rockspecUrl, arch = c.srcUrl and "src" or "rockspec" }
		saveUrlCache()
	end

	return c.version, c.rockspecUrl, c.srcUrl, nil
end

--- Where the rockspec of a URL is kept once it was read.
---@param url string
function client.rockspecCacheFile(url)
	return path.join(dirs.getRockspecCacheDir(), (url:gsub("[^%w]", "_")))
end

return client

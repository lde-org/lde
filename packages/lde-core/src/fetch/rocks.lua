--- Asks luarocks.org which rocks and versions there are. What it learns is kept in the user's lde directory, so
--- that all trees share it.
const fs = require("fs")
const luarocks = require("luarocks")
const path = require("path")
const util = require("util")

const json = require("lde-core.base.json")
const progress = require("lde-core.base.progress")
const dirs = require("lde-core.home.dirs")
const cache = require("lde-core.fetch.cache")
const collectNames = require("lde-core.fetch.rock-names")

const curl = util.lazy(|| -> require("curl-sys"))
const Archive = util.lazy(|| -> require("archive"))

const client = {}

-- Only has what runs with Lua 5.1, as LuaJIT does.
const MANIFEST_URL = "https://luarocks.org/manifest-5.1.zip"
const MANIFEST_ENTRY = "manifest-5.1"
const MANIFEST_SECONDS = 60 * 60 * 24

---@alias lde.RockArch "src" | "rockspec"
---@alias lde.RockUrl { url: string, arch: lde.RockArch }

local function manifestPath() return path.join(dirs.getUserDir(), "luarocks-manifest.raw") end
local function urlCachePath() return path.join(dirs.getUserDir(), "luarocks-url-cache-5.1.json") end
local function namesPath() return path.join(dirs.getUserDir(), "luarocks-names-5.1.json") end

---@param file string
---@return number # 0 if it does not exist.
local function modifiedAt(file)
	const stat = fs.stat(file)
	return stat and tonumber(stat.modifyTime) or 0
end

--- Changes whenever a name could stand for another version than before.
---@return string
function client.getResolutionStamp()
	const urls, manifest = urlCachePath(), manifestPath()
	return ("%s\n%d\n%s\n%d"):format(urls, modifiedAt(urls), manifest, modifiedAt(manifest))
end

---@return string? raw
---@return string? err
local function downloadManifest()
	const response, err = curl().get(MANIFEST_URL)
	if not response then return nil, "Failed to fetch manifest: " .. (err or "") end
	if response.status ~= 200 then return nil, "Failed to fetch manifest: luarocks.org answers " .. response.status end
	const raw, readError = Archive().new(response.body):read(MANIFEST_ENTRY)
	if not raw then return nil, "Failed to read manifest from zip: " .. (readError or "") end
	return raw
end

local loadedManifest ---@type luarocks.Manifest?

---@return luarocks.Manifest?
---@return string? err
function client.getManifest()
	if loadedManifest then return loadedManifest end

	const file = manifestPath()
	local raw = os.time() - modifiedAt(file) < MANIFEST_SECONDS and fs.read(file) or nil
	if not raw then
		const activity = progress.start("Reading the list of rocks")
		local err
		raw, err = downloadManifest()
		activity:finish(raw and "Read the list of rocks" or nil)
		if not raw then return nil, err end
		cache.write(file, raw)
	end
	loadedManifest = luarocks.Manifest.new(raw)
	return loadedManifest
end

--- Where the newest version of a rock was, for each name that was looked up without a version. They outlive the
--- manifest they are from, for work without a network.
local urls ---@type table<string, lde.RockUrl>?
--- Whether they are not older than the manifest, so that a name still stands for its newest version.
local isFresh = false

---@param isOffline boolean? # An old URL is better than none then.
---@return table<string, lde.RockUrl>
local function loadUrls(isOffline)
	if urls then return urls end
	const cachedAt = modifiedAt(urlCachePath())
	isFresh = isOffline or cachedAt == 0 or cachedAt >= modifiedAt(manifestPath())

	const loaded = {} ---@type table<string, lde.RockUrl>
	for name, entry in pairs(json.read(urlCachePath()) or {}) do
		if type(entry) == "table" then loaded[name] = entry --[[@as lde.RockUrl]] end
	end
	urls = loaded
	return loaded
end

---@param name string
---@param url string
---@param arch lde.RockArch
local function rememberUrl(name, url, arch)
	const known = loadUrls()
	known[name] = { url = url, arch = arch }
	cache.write(urlCachePath(), json.encode(known))
end

---@return string[] # Of all rocks. Empty as long as there is no manifest.
function client.getManifestNames()
	const file, manifestAt = namesPath(), modifiedAt(manifestPath())
	-- In the same second either of them may be the older one.
	if manifestAt > 0 and modifiedAt(file) > manifestAt then
		const known = json.read(file)
		if known then return known --[[@as string[] ]] end
	end

	const names = collectNames(fs.read(manifestPath()) or "")
	cache.write(file, json.encode(names))
	return names
end

--- Where a rock is, without downloading it.
---@param name string
---@param version string?
---@param isOffline boolean? # Only uses what is known already.
---@return string? url
---@return lde.RockArch? arch
---@return string? err
function client.resolveSource(name, version, isOffline)
	const known = loadUrls(isOffline)[name]
	if known and not version and isFresh then return known.url, known.arch end
	if isOffline then return nil, nil, "offline: '" .. name .. "' is not cached (run once online to cache it)" end

	const manifest, err = client.getManifest()
	if not manifest then return nil, nil, err end
	const url, arch, urlError = luarocks.getUrl(manifest, name, version)
	if not url or not arch then return nil, nil, urlError end
	if not version then rememberUrl(name, url, arch) end
	return url, arch
end

--- The version is only written in the name of the file.
---@param name string
---@param known lde.RockUrl
---@return string?
local function versionOf(name, known)
	const file = path.basename(known.url)
	if file:sub(1, #name + 1) ~= name .. "-" then return nil end
	return file:sub(#name + 2):match(known.arch == "src" and "^(.+)%.src%.rock$" or "^(.+)%.rockspec$")
end

--- The newest version which a constraint allows.
---@param name string
---@param constraint string? # "latest" does not trust what was found before.
---@return string? version
---@return string? rockspecUrl
---@return string? srcUrl
---@return string? err
function client.resolveBest(name, constraint)
	const known = loadUrls()[name]
	if known and isFresh and not constraint then
		const version = versionOf(name, known)
		if version and known.arch == "rockspec" then return version, known.url end
		if version then return version, (known.url:gsub("%.src%.rock$", ".rockspec")), known.url end
	end

	const manifest, err = client.getManifest()
	if not manifest then return nil, nil, nil, err end
	const wanted = constraint ~= "latest" and constraint or nil
	const best = luarocks.listBest(manifest, name, wanted)[1]
	if not best then
		return nil, nil, nil, "No version of '" .. name .. "'" .. (wanted and " satisfies: " .. wanted or " found")
	end

	const url = best.srcUrl or best.rockspecUrl
	if not wanted and url then rememberUrl(name, url, best.srcUrl and "src" or "rockspec") end
	return best.version, best.rockspecUrl, best.srcUrl
end

--- Where the rockspec of a URL is kept once it was read.
---@param url string
---@return string
function client.rockspecCacheFile(url)
	return path.join(dirs.getRockspecCacheDir(), (url:gsub("[^%w]", "_")))
end

return client

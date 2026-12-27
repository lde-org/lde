--- Asks luarocks.org which rocks and versions there are. What it learns is kept in the user's lde directory, so
--- that all trees share it.
const fs = require("fs")
const manifests = require("rocked.manifest")
const path = require("path")
const util = require("util")

const json = require("lde-core.base.json")
const progress = require("lde-core.base.progress")
const dirs = require("lde-core.home.dirs")
const cache = require("lde-core.fetch.cache")
const freshness = require("lde-core.fetch.freshness")
const http = require("lde-core.fetch.http")
const collectNames = require("lde-core.fetch.rock-names")

const Archive = util.lazy(|| -> require("archive"))

const client = {}

-- Only has what runs with Lua 5.1, as LuaJIT does.
const MANIFEST_URL = "https://luarocks.org/manifest-5.1.zip"
const MANIFEST_ENTRY = "manifest-5.1"
const MANIFEST_SECONDS = 60 * 60 * 24
--- For those who need the newest one. Several commands in a row need not all ask.
const NEWEST_SECONDS = 60

---@alias lde.RockArch "src" | "rockspec"
---@alias lde.RockUrl { url: string, arch: lde.RockArch }

local function manifestPath() return path.join(dirs.getUserDir(), "luarocks-manifest.raw") end
local function manifestReleasePath() return path.join(dirs.getUserDir(), "luarocks-manifest.json") end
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

---@param response fetch.Response
---@return string? raw
---@return string? err
local function unzip(response)
	const raw, err = Archive().new(response.body):read(MANIFEST_ENTRY)
	return raw, not raw and "it cannot be unpacked: " .. (err or "") or nil
end

local loadedManifest ---@type rocked.Manifest?
local isNewest = false

--- The list of all rocks. It is only downloaded if there is another one than before.
---@param isNewestNeeded boolean? # Asks for changes, also if that was done today.
---@return rocked.Manifest?
---@return string? err
function client.getManifest(isNewestNeeded)
	if loadedManifest and (isNewest or not isNewestNeeded) then return loadedManifest end
	isNewest = isNewestNeeded == true

	const file, release = manifestPath(), manifestReleasePath()
	const known = fs.read(file)
	const activity = progress.start("Reading the list of rocks")
	local newer, err = freshness.getNewer(release, MANIFEST_URL, isNewestNeeded and NEWEST_SECONDS or MANIFEST_SECONDS, known ~= nil)
	local raw = known
	if newer then
		raw, err = unzip(newer)
		if raw then
			cache.write(file, raw)
			freshness.remember(release, freshness.fingerprintOf(newer))
		end
	end
	activity:finish()
	-- An old list is better than none.
	raw = raw or known
	if not raw then return nil, "Failed to fetch the list of rocks: " .. (err or "unknown error") end
	if not loadedManifest or raw ~= known then loadedManifest = manifests.Manifest.new(raw) end
	return loadedManifest
end

local userManifests = {} ---@type table<string, rocked.Manifest>

--- "user/name" is a rock of that user, which need not be the one that everybody else gets for the name. It is not in the
--- list of all rocks then.
---@param user string
---@param name string
---@param constraint string?
---@return { version: string, rockspecUrl: string?, srcUrl: string? }?
---@return string? err
local function findOfUser(user, name, constraint)
	const base = "https://luarocks.org/manifests/" .. user
	local manifest = userManifests[user]
	if not manifest then
		const response, err = http.get(base .. "/manifest-5.1")
		if not response then return nil, "Failed to fetch the rocks of " .. user .. ": " .. (err or "") end
		manifest = manifests.Manifest.new(response.body)
		userManifests[user] = manifest
	end
	const best = manifests.listBest(manifest, name, constraint)[1]
	if not best then return nil, "No version of '" .. user .. "/" .. name .. "'" .. (constraint and " satisfies: " .. constraint or " found") end
	---@param url string?
	---@return string?
	local function move(url) return url and base .. "/" .. path.basename(url) end
	return { version = best.version, rockspecUrl = move(best.rockspecUrl), srcUrl = move(best.srcUrl) }
end

--- What a manifest says about a rock. If it does not know it, there may be a newer one that does.
---@param name string
---@param constraint string?
---@param isNewestNeeded boolean
---@return { version: string, rockspecUrl: string?, srcUrl: string? }?
---@return string? err
local function findBest(name, constraint, isNewestNeeded)
	const user, rock = name:match("^([^/]+)/([^/]+)$")
	if user and rock then return findOfUser(user, rock, constraint) end
	const manifest, err = client.getManifest(isNewestNeeded)
	if not manifest then return nil, err end
	const best = manifests.listBest(manifest, name, constraint)[1]
	if best then
		-- LuaRocks takes one which is installed already, if there is one for all systems. The source may be gone.
		for _, entry in ipairs(not best.srcUrl and best.rockspecUrl and (manifest:package(name) or {})[best.version] or {}) do
			if entry.arch == "all" then best.srcUrl = (best.rockspecUrl or ""):gsub("%.rockspec$", ".all.rock") end
		end
		return best
	end
	if not isNewestNeeded then return findBest(name, constraint, true) end
	return nil, "No version of '" .. name .. "'" .. (constraint and " satisfies: " .. constraint or " found")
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

	const best, err = findBest(name, version, false)
	const url = best?.srcUrl or best?.rockspecUrl
	if not best or not url then return nil, nil, err or "'" .. name .. "' cannot be downloaded" end
	const arch = best.srcUrl and "src" or "rockspec" ---@type lde.RockArch
	if not version then rememberUrl(name, url, arch) end
	return url, arch
end

--- The version is only written in the name of the file.
---@param name string
---@param known lde.RockUrl
---@return string?
local function versionOf(name, known)
	const file = path.basename(known.url)
	name = path.basename(name)
	if file:sub(1, #name + 1) ~= name .. "-" then return nil end
	return file:sub(#name + 2):match(known.arch == "src" and "^(.+)%.%a+%.rock$" or "^(.+)%.rockspec$")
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
		if version then return version, (known.url:gsub("%.%a+%.rock$", ".rockspec")), known.url end
	end

	const wanted = constraint ~= "latest" and constraint or nil
	const best, err = findBest(name, wanted, constraint == "latest")
	if not best then return nil, nil, nil, err end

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

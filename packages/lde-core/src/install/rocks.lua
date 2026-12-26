--- Opens packages of luarocks.org which are no dependency of anything: to add them, or to run them.
const fs = require("fs")
const path = require("path")

const RockSource = require("lde-core.install.source.rock")
const client = require("lde-core.fetch.rocks")
const dirs = require("lde-core.home.dirs")
const download = require("lde-core.fetch.download")
const errors = require("lde-core.base.error")
const packages = require("lde-core.package")
const progress = require("lde-core.base.progress")
const srcRock = require("lde-core.fetch.src-rock")

const rocks = {}

--- A rock which was unpacked once. Its directory is called like <host>_<name>-<version>.src.rock.
---@param name string
---@return lde.Package?
---@return string? err
local function openUnpacked(name)
	for entry in fs.readdir(dirs.getTarCacheDir()) or || -> nil do
		const start = entry.name:find(name .. "-", 1, true)
		-- "cjson" is not "lua-cjson".
		if start and start > 1 and not entry.name:sub(start - 1, start - 1):find("[%w%-]") then
			const dir, rockspec = srcRock.materialize(path.join(dirs.getTarCacheDir(), entry.name))
			if dir then return packages.openRock(dir, rockspec, true) end
		end
	end
	return nil, "offline: '" .. name .. "' is not cached (run once online to cache it)"
end

---@param source lde.install.RockSource
---@param name string
---@param isOffline boolean?
---@return lde.Package?
---@return string? err
local function open(source, name, isOffline)
	const metadata = source:metadata()
	if metadata and isOffline then return openUnpacked(name) end
	if metadata then
		const isDone, err = download.file(metadata.url, metadata.file)
		if not isDone then return nil, "Failed to download " .. metadata.url .. ": " .. (err or "unknown error") end
	end
	if not source:isFetched() then
		if isOffline then return openUnpacked(name) end
		const activity = progress.start(name, { info = "downloading" })
		const isDone, err = source:fetch(activity)
		activity:finish(isDone and "Downloaded " .. name or nil)
		if not isDone then return nil, err end
	end
	return source:open()
end

---@param name string
---@param version string? # Or a range.
---@param isOffline boolean? # Only use what was downloaded before.
---@return lde.Package?
---@return string? err
function rocks.open(name, version, isOffline)
	if isOffline then
		const url, arch = client.resolveSource(name, version, true)
		if not url then return openUnpacked(name) end
		return open(RockSource.new(name, arch == "rockspec" and url or nil, arch == "src" and url or nil), name, true)
	end
	const isFound, source = pcall(RockSource.create, name, { luarocks = name, version = version })
	if not isFound then return nil, errors.message(source) end
	return open(source --[[@as lde.install.RockSource]], name)
end

return rocks

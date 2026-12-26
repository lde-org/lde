const ansi = require("ansi")
const manifests = require("rocked.manifest")
const semver = require("semver")

const console = require("lde-core.base.console")
const project = require("lde.util.project")
const registry = require("lde-core.fetch.registry")
const rocksClient = require("lde-core.fetch.rocks")

---@class lde.outdated.Versions
---@field current string?
---@field latest string?
---@field source string? # Where it is from, if not from the registry of lde.

--- The version of a rock is in the names of its files.
---@param url string?
---@param name string
---@return string?
local function versionIn(url, name)
	const file = url and url:match("([^/]+)$") or ""
	if file:sub(1, #name + 1) ~= name .. "-" then return nil end
	const rest = file:sub(#name + 2)
	return rest:match("^(.+)%.rockspec$") or rest:match("^(.+)%.src%.rock$") or rest:match("^(.+)%.tar%.gz$")
end

---@param name string
---@param info lde.Dependency
---@return lde.outdated.Versions?
---@return string? err
local function checkRock(name, info)
	const manifest, err = rocksClient.getManifest(true)
	if not manifest then return nil, err end
	const rock = info.name or info.luarocks or name
	return {
		-- lde.json may have a range. What is installed is in the lockfile.
		current = versionIn(info.archive, rock),
		latest = manifests.listBest(manifest, rock)[1]?.version,
		source = "luarocks",
	}
end

---@param name string
---@param info lde.Dependency
---@return lde.outdated.Versions?
---@return string? err
local function checkRegistry(name, info)
	registry.syncRegistry(true)
	const portfile, err = registry.lookupRegistryPackage(info.name or name)
	if not portfile then return nil, err end
	-- A range installs the newest version it allows.
	const current = semver.maxSatisfying(portfile.versions, assert(info.version)) or assert(info.version)
	local latest = current
	for version in pairs(portfile.versions or {}) do
		if semver.compare(version, latest) > 0 then latest = version end
	end
	return { current = current, latest = latest }
end

local function run()
	const rows = {} ---@type string[][]
	for name, info in pairs(project.open():getDependencies()) do
		const check = info.luarocks and checkRock or info.version and checkRegistry
		if not check then continue end
		const versions, err = check(name, info)
		if not versions then
			console.warning(name .. ": " .. (err or "unknown error"))
		elseif versions.current and versions.latest and versions.current ~= versions.latest then
			rows[#rows + 1] = {
				name, ansi.colorize("gray", versions.current) .. " → " .. ansi.colorize("green", versions.latest),
				ansi.colorize("gray", versions.source or ""),
			}
		end
	end
	if #rows == 0 then return console.success("Up to date") end
	table.sort(rows, |a, b| -> assert(a[1]) < assert(b[1]))
	console.table(rows)
end

---@type lde.Command
return {
	name = "outdated",
	usage = "lde outdated",
	summary = "Show what has a newer version",
	description = "Show dependencies with newer versions available.",
	run = run,
}

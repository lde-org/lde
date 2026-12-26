--- Finds packages by a part of their name, description or tags.
const fs = require("fs")
const luarocks = require("luarocks")
const path = require("path")
const semver = require("semver")

const json = require("lde-core.base.json")
const registry = require("lde-core.fetch.registry")
const rocksClient = require("lde-core.fetch.rocks")

const finder = {}

---@class lde.search.Result
---@field name string
---@field isRock boolean
---@field description string?
---@field latest string? # Not known yet for a rock.
---@field rank integer # The best is 0.

---@param query string
---@param name string
---@return integer? # Nothing if it is not in the name.
local function rankName(query, name)
	const at = name:lower():find(query, 1, true)
	if not at then return nil end
	return #name == #query and 0 or at == 1 and 1 or 2
end

---@param query string
---@param portfile lde.Portfile
---@return boolean
local function isMentioned(query, portfile)
	const text = (portfile.description or "") .. "\n" .. table.concat(portfile.tags or {}, "\n")
	return text:lower():find(query, 1, true) ~= nil
end

---@param query string
---@param into lde.search.Result[]
local function searchRegistry(query, into)
	-- Without a network, what is known from the last time is better than nothing.
	pcall(registry.syncRegistry)
	const directory = path.join(registry.getRegistryDir(), "packages")
	if not fs.isdir(directory) then return end
	for file in fs.scan(directory, "**" .. path.separator .. "*.json") do
		const portfile = json.read(path.join(directory, file)) --[[@as lde.Portfile?]]
		const rank = portfile and (rankName(query, portfile.name) or isMentioned(query, portfile) and 3)
		if portfile and rank then
			local latest ---@type string?
			for version in pairs(portfile.versions or {}) do
				if not latest or semver.compare(version, latest) > 0 then latest = version end
			end
			into[#into + 1] = {
				name = portfile.name, isRock = false, description = portfile.description, latest = latest, rank = rank,
			}
		end
	end
end

---@param query string
---@param into lde.search.Result[]
local function searchRocks(query, into)
	if not rocksClient.getManifest() then return end
	for _, name in ipairs(rocksClient.getManifestNames()) do
		const rank = rankName(query, name)
		if rank then into[#into + 1] = { name = name, isRock = true, rank = rank } end
	end
end

--- Sorted, the best first.
---@param query string # In lower case.
---@param hasOnlyRocks boolean
---@return lde.search.Result[]
function finder.find(query, hasOnlyRocks)
	const results = {} ---@type lde.search.Result[]
	if not hasOnlyRocks then searchRegistry(query, results) end
	searchRocks(query, results)
	table.sort(results, function(one, other)
		if one.rank ~= other.rank then return one.rank < other.rank end
		if one.isRock ~= other.isRock then return other.isRock end
		return one.name < other.name
	end)
	return results
end

--- For a rock it is only read when it is shown: there are thousands of them in one large file.
---@param result lde.search.Result
---@return string
function finder.getLatest(result)
	if not result.latest then
		const manifest = result.isRock and rocksClient.getManifest() or nil
		const best = manifest and luarocks.listBest(manifest, result.name)[1] or nil
		result.latest = best?.version or ""
	end
	return result.latest or ""
end

return finder

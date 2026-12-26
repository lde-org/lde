const ansi = require("ansi")
const tui = require("tui")
const console = require("lde-core.base.console")
const clap = require("clap")
const fs = require("fs")
const path = require("path")
const json = require("json")
const semver = require("semver")

const rocksClient = require("lde-core.fetch.rocks")
const registry = require("lde-core.fetch.registry")
const errors = require("lde-core.base.error")
const Package = require("lde-core.package")
const luarocks = require("luarocks")
const prompt = require("lde.util.prompt")

const DEFAULT_LIMIT = 10
const VERSION_WIDTH = 9
const MAX_NAME_WIDTH = 32

---@class lde.search.Result
---@field name string
---@field description string?
---@field latest string?
---@field kind "registry"|"rocks"
---@field rank number? # computed sort rank

---@param query string # already lowercased
---@param s string?
local function matches(query, s)
	return s?.:lower():find(query, 1, true) ~= nil
end

---@param query string # already lowercased
---@param tags string[]?
local function matchesTag(query, tags)
	if type(tags) ~= "table" then return false end
	for _, tag in ipairs(tags) do
		if type(tag) == "string" and matches(query, tag) then return true end
	end
	return false
end

---@param query string
---@param name string
---@param description string?
---@return number
local function rank(query, name, description)
	const lname = name:lower()
	if lname == query then return 0 end
	if lname:sub(1, #query) == query then return 1 end
	if lname:find(query, 1, true) then return 2 end
	return 3 -- description or tag match only
end

---@param versions table<string, string>?
local function latestVersion(versions)
	local latest ---@type string?
	for v in pairs(versions or {}) do
		if latest == nil or semver.compare(v, latest) > 0 then latest = v end
	end
	return latest
end

---@param query string
local function searchRegistry(query)
	---@type lde.search.Result[]
	local results = {}
	local packagesDir = path.join(registry.getRegistryDir(), "packages")
	if fs.isdir(packagesDir) then
		for rel in fs.scan(packagesDir, "**" .. path.separator .. "*.json") do
			const content = fs.read(path.join(packagesDir, rel))
			const ok, portfile = pcall(json.decode, content or "")
			if ok and type(portfile) == "table" and type(portfile.name) == "string"
				and (matches(query, portfile.name) or matches(query, portfile.description)
					or matchesTag(query, portfile.tags)) then
				results[#results + 1] = {
					name = portfile.name,
					description = portfile.description,
					latest = latestVersion(portfile.versions),
					kind = "registry",
				}
			end
		end
	end
	return results
end

--- Manifest names only; version keys are excluded by requiring a version block.
---@param query string
local function searchRocks(query)
	local manifest = rocksClient.getManifest()
	if not manifest then return {} end

	---@type lde.search.Result[]
	local results = {}
	for _, name in ipairs(rocksClient.getManifestNames()) do
		if type(name) == "string" and name:lower():find(query, 1, true) then
			results[#results + 1] = { name = name, kind = "rocks" }
		end
	end
	return results
end

--- Lazily parses the rock's manifest block on first use, keeping large queries cheap.
---@param r lde.search.Result
local function ensureLatest(r)
	if r.latest ~= nil then return end
	local manifest = rocksClient.getManifest()
	if manifest then
		const best = luarocks.listBest(manifest, r.name)
		r.latest = best[1] ? best[1].version : nil
	end
end

--- `json   0.1.5  A JSON parser`
---@param r lde.search.Result
---@param nameWidth integer
local function formatRow(r, nameWidth)
	ensureLatest(r)
	-- The list of luarocks has no descriptions.
	return table.concat({
		ansi.pad(r.name, nameWidth),
		ansi.colorize("green", ansi.pad(r.latest or "", VERSION_WIDTH)),
		ansi.colorize("gray", r.kind == "rocks" and "luarocks" or r.description or ""),
	}, "  ")
end

---@param results lde.search.Result[]
---@param count integer
local function widestName(results, count)
	local width = 0
	for index = 1, math.min(count, #results) do width = math.max(width, ansi.width(assert(results[index]).name)) end
	return math.min(width, MAX_NAME_WIDTH)
end

---@param r lde.search.Result
---@param inPackage boolean
local function runAction(r, inPackage)
	local name = r.kind == "rocks" and ("rocks:" .. r.name) or r.name
	const command = inPackage ? "lde.commands.add" : "lde.commands.install"
	require(command)(clap.parse({ name }))
end

---@param results lde.search.Result[]
---@param limit number
---@param inPackage boolean
---@return lde.search.Result?
local function selectResult(results, limit, inPackage)
	const nameWidth = widestName(results, #results)
	const index = tui.list({
		terminal = prompt.terminal,
		height = limit,
		count = function() return #results end,
		line = function(at) return formatRow(assert(results[at]), nameWidth) end,
		footer = "enter to " .. (inPackage and "add" or "install") .. ", esc to leave",
	})
	return index and results[index]
end

---@param args clap.Args
local function search(args)
	const showAll = args:flag("all")
	args:flag("rocks") -- accepted for compatibility; rocks are included by default
	const rawQuery = args:pop()
	if not rawQuery then
		errors.raise("Usage: lde search <query> [--all]", {
			hint = "Searches the lde registry and luarocks; rocks:<query> searches luarocks only.",
		})
	end ---@cast rawQuery -nil

	local rocksOnly = false
	local query = rawQuery
	if query:sub(1, 6) == "rocks:" then
		rocksOnly = true
		query = query:sub(7)
	end
	if query == "" then
		errors.raise("Usage: lde search <query> [--all]", {
			hint = "Searches the lde registry and luarocks; rocks:<query> searches luarocks only.",
		})
	end ---@cast query -nil
	query = query:lower()

	---@type lde.search.Result[]
	local results = {}
	if not rocksOnly then
		const regOk = pcall(registry.syncRegistry)
		if regOk then
			for _, r in ipairs(searchRegistry(query)) do results[#results + 1] = r end
		end
	end
	for _, r in ipairs(searchRocks(query)) do results[#results + 1] = r end

	for _, r in ipairs(results) do r.rank = rank(query, r.name, r.description) end
	table.sort(results, function(a, b)
		const aRank, bRank = a.rank or 0, b.rank or 0
		if aRank ~= bRank then return aRank < bRank end
		if a.kind ~= b.kind then return a.kind == "registry" end
		return a.name < b.name
	end)

	local total = #results
	if total == 0 then
		console.info("No package matches '" .. query .. "'")
		return
	end

	const inPackage = Package.open() ~= nil
	local limit = showAll and total or DEFAULT_LIMIT

	if prompt.isInteractive then
		local picked = selectResult(results, limit, inPackage)
		if picked then
			runAction(picked, inPackage)
		end
		return
	end

	const nameWidth = widestName(results, limit)
	for index = 1, math.min(limit, total) do print((formatRow(assert(results[index]), nameWidth):gsub("%s+$", ""))) end
	if total > limit then print(ansi.colorize("gray", (total - limit) .. " more, shown with --all")) end
end

return search

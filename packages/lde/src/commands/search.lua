const ansi = require("ansi")
const clap = require("clap")
const fs = require("fs")
const path = require("path")
const json = require("json")
const semver = require("semver")

const rocksClient = require("lde-core.rocks.client")
const registry = require("lde-core.global.registry")
const errors = require("lde-core.error")
const Package = require("lde-core.package")
const luarocks = require("luarocks")
const prompt = require("lde.util.prompt")

const DEFAULT_LIMIT = 10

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

---@param r lde.search.Result
local function formatRow(r)
	-- The manifest has no descriptions, so rock rows are marker + name + version.
	local prefix = ""
	if r.kind == "rocks" then
		prefix = ansi.supportsEmoji() ? "🪨 " : "R "
	end
	local desc = r.description ? ("  " .. r.description) : ""
	const ver = r.latest ? (" (" .. r.latest .. ")") : ""
	return ansi.format("{green}%s%s{reset}%s{gray}%s{reset}", prefix, r.name, desc, ver)
end

---@param inPackage boolean
local function actionVerb(inPackage)
	return inPackage ? "lde add" : "lde install"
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
local function selectResult(results, limit, inPackage)
	const raw = jit.os == "Windows" ? require("readline.raw.windows") : require("readline.raw.posix")
	local total = #results
	const window = math.min(limit, total)
	local cursor = 1
	local offset = 0

	local function rowText(r, isSelected)
		const marker = isSelected ? "{green}>{reset} " : "  "
		local text = formatRow(r)
		if isSelected then text = ansi.format("{underline}%s{reset}", text) end
		return ansi.format(marker .. "%s", text)
	end

	local function visible()
		const out = {}
		for i = offset + 1, offset + window do
			ensureLatest(results[i])
			out[#out + 1] = rowText(results[i], i == cursor)
		end
		return out
	end

	local function footer()
		const hidden = total - (offset + window)
		local verb = actionVerb(inPackage)
		if hidden > 0 then
			return ansi.format("{gray}Enter to {reset}{yellow}%s{reset}{gray} · %d more below · ↑/↓ select · q/esc cancel{reset}", verb, hidden)
		end
		return ansi.format("{gray}Enter to {reset}{yellow}%s{reset}{gray} · ↑/↓ select · q/esc cancel{reset}", verb)
	end

	local lastCount = 0
	---@param lines string[]
	local function draw(lines)
		if lastCount > 0 then
			io.write("\r\x1b[" .. (lastCount + 1) .. "A\r")
		end
		for _, line in ipairs(lines) do
			io.write("\r\x1b[2K" .. line .. "\n")
		end
		for i = #lines + 1, lastCount do
			io.write("\r\x1b[2K\n")
		end
		io.write("\r\x1b[2K" .. footer() .. "\n")
		io.flush()
		lastCount = #lines
	end

	---@param delta number
	local function move(delta)
		cursor = math.max(1, math.min(total, cursor + delta))
		if cursor > offset + window then offset = cursor - window end
		if cursor <= offset then offset = cursor - 1 end
		draw(visible())
	end

	raw.enterRaw()
	io.write("\x1b[?25l")
	io.flush()

	draw(visible())

	local done = false
	local picked ---@type lde.search.Result?
	while not done do
		const ch = raw.readByte()
		if ch == nil or ch == "\x03" or ch == "q" or ch == "Q" then
			done = true
		elseif ch == "\r" or ch == "\n" then
			picked = results[cursor]
			done = true
		elseif ch == "\x1b" and not prompt.escSequencePending() then
			done = true
		elseif ch == "\x1b[A" then -- Windows returns the whole sequence at once
			move(-1)
		elseif ch == "\x1b[B" then
			move(1)
		elseif ch == "\x1b" then -- POSIX: escape byte, then [, then a letter
			local a = raw.readByte()
			if a == "[" then
				const b = raw.readByte()
				if b == "A" then move(-1)
				elseif b == "B" then move(1) end
			else
				done = true
			end
		elseif ch == "k" then
			move(-1)
		elseif ch == "j" then
			move(1)
		end
	end

	raw.exitRaw()
	-- Raw mode disables OPOST, so the cursor sits on the blank line below the footer; \r parks it at column 0.
	io.write("\r")
	io.write("\x1b[?25h")
	io.flush()
	return picked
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
		ansi.note("No packages found matching '{yellow}%s{reset}'.", query)
		ansi.tip("Browse the luarocks registry: https://luarocks.org/search?q=%s", query)
		return
	end

	ansi.printf("Found {green}%d{reset} package%s matching {yellow}'%s'{reset}{gray}:{reset}",
		total, total == 1 ? "" : "s", query)

	const inPackage = Package.open() ~= nil
	local limit = showAll and total or DEFAULT_LIMIT

	if prompt.interactive then
		local picked = selectResult(results, limit, inPackage)
		if picked then
			runAction(picked, inPackage)
		end
		return
	end

	local shown = 0
	for _, r in ipairs(results) do
		if shown >= limit then break end
		ensureLatest(r)
		print(formatRow(r))
		shown += 1
	end
	if total > limit then
		print("  " .. ansi.format("{gray}… and %d more (run in a terminal to browse and select){reset}", total - limit))
	end
end

return search

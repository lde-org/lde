const ansi = require("ansi")
const console = require("lde-core.base.console")
const semver = require("semver")
const luarocks = require("luarocks")
const rocksClient = require("lde-core.fetch.rocks")
const Package = require("lde-core.package")
const errors = require("lde-core.base.error")
const registry = require("lde-core.fetch.registry")

---@param _args clap.Args
local function outdated(_args)
	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	const deps = pkg:getDependencies()
	const rows = {} ---@type string[][]

	---@param name string
	---@param current string
	---@param latest string
	---@param source string?
	local function add(name, current, latest, source)
		rows[#rows + 1] = {
			name, ansi.colorize("gray", current) .. " → " .. ansi.colorize("green", latest),
			ansi.colorize("gray", source or ""),
		}
	end

	for name, depInfo in pairs(deps) do
		if depInfo.luarocks then
			-- Compare against the version pinned in the lockfile (the archive URL), not the rockspec constraint (">= 1.6").
			local manifest, merr = rocksClient.getManifest()
			if not manifest then
				console.warning(name .. ": " .. (merr or "unknown error"))
				goto continue
			end

			const rocksName = depInfo.name or depInfo.luarocks
			const pattern = rocksName:gsub("%p", "%%%0") -- "lua-cjson" is no pattern
			const latestUrl = luarocks.getRockspecUrl(manifest --[[@as luarocks.Manifest]], rocksName)
			if not latestUrl then goto continue end

			local latest = latestUrl:match(pattern .. "%-([^/]+)%.rockspec$")
			local current
			if depInfo.archive then
				current = depInfo.archive:match(pattern .. "%-([^/]+)%.src%.rock$")
					or depInfo.archive:match(pattern .. "%-([^/]+)%.tar%.gz$")
			end

			if latest and current and latest ~= current then
				add(name, current, latest, "luarocks")
			end
		elseif depInfo.version then
			registry.syncRegistry()
			const portfile, rerr = registry.lookupRegistryPackage(depInfo.name or name)
			if not portfile then
				console.warning(name .. ": " .. (rerr or "unknown error"))
				goto continue
			end

			-- A range ("0.1") resolves to the newest version it allows, so that is what currently installs; an exact pin resolves to itself.
			local current = semver.maxSatisfying(portfile.versions, depInfo.version)
			if not current then current = depInfo.version end ---@cast current -nil
			local latest = current
			for v in pairs(portfile.versions or {}) do
				if semver.compare(v, latest) > 0 then latest = v end
			end

			if latest ~= current then
				add(name, current, latest)
			end
		end
		::continue::
	end

	if #rows == 0 then
		console.success("Up to date")
	else
		table.sort(rows, |a, b| -> a[1] < b[1])
		console.table(rows)
	end
end

return outdated

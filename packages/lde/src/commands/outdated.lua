const ansi = require("ansi")
const semver = require("semver")
const luarocks = require("luarocks")
const rocksClient = require("lde-core.rocks.client")
const Package = require("lde-core.package")
const errors = require("lde-core.error")
const registry = require("lde-core.global.registry")

---@param _args clap.Args
local function outdated(_args)
	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	const deps = pkg:getDependencies()
	local found = false

	for name, depInfo in pairs(deps) do
		if depInfo.luarocks then
			-- Compare against the version pinned in the lockfile (the archive URL), not the rockspec constraint (">= 1.6").
			local manifest, merr = rocksClient.getManifest()
			if not manifest then
				ansi.printf("{red}%s: %s", name, merr)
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
				ansi.printf("{yellow}%s{reset}  {gray}%s{reset} → {green}%s {gray}(luarocks)", name, current, latest)
				found = true
			end
		elseif depInfo.version then
			registry.syncRegistry()
			const portfile, rerr = registry.lookupRegistryPackage(depInfo.name or name)
			if not portfile then
				ansi.printf("{red}%s: %s", name, rerr)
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
				ansi.printf("{yellow}%s{reset}  {gray}%s{reset} → {green}%s", name, current, latest)
				found = true
			end
		end
		::continue::
	end

	if not found then
		ansi.printf("{green}All dependencies are up to date.")
	end
end

return outdated

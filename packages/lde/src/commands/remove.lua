const json = require("json")
const console = require("lde-core.base.console")
const fs = require("fs")
const path = require("path")

const safeJson = require("lde-core.base.json")
const Package = require("lde-core.package")
const errors = require("lde-core.base.error")
const Lockfile = require("lde-core.package.lockfile")

---@param name string
local function removeOne(name)
	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	local configPath = pkg:getConfigPath()

	const configRaw = fs.read(configPath)
	if not configRaw then
		errors.raise("Failed to read config: " .. configPath)
	end ---@cast configRaw -nil

	const config, derr = safeJson.decode(configRaw)
	if not config then
		errors.raise("Failed to parse " .. configPath .. ": " .. derr)
	end ---@cast config -nil

	-- The name may be in either dependencies or devDependencies; remove from whichever holds it.
	const inDeps = config.dependencies and config.dependencies[name] ~= nil
	const inDevDeps = config.devDependencies and config.devDependencies[name] ~= nil

	if not inDeps and not inDevDeps then
		console.warning("'" .. name .. "' is no dependency of this package")
		return
	end

	if inDeps then json.removeField(config.dependencies, name) end
	if inDevDeps then json.removeField(config.devDependencies, name) end

	fs.write(configPath, json.encode(config))

	const lockfile = pkg:readLockfile()
	if lockfile then
		lockfile.raw.dependencies = lockfile.raw.dependencies or {}
		json.removeField(lockfile.raw.dependencies, name)
		-- Hash the canonical view install compares against: `package` aliases are
		-- normalized to `name` on read, so the raw decoded table would differ.
		lockfile:setManifestHash(Lockfile.manifestHash(pkg:reloadConfig()))
		lockfile:save()
	end

	fs.delete(path.join(pkg:getModulesDir(), ".installed"))

	console.removed(name, not inDeps and "dev" or nil)
end

---@param args clap.Args
local function remove(args)
	const names = args:drain()
	if #names == 0 then
		errors.raise("Usage: lde remove <name>...")
	end
	for _, name in ipairs(names) do removeOne(name) end
end

return remove

--- Reads lde.json.
const fs = require("fs")
const json = require("json")
const path = require("path")

const safeJson = require("lde-core.base.json")
const Config = require("lde-core.package.config")

const manifest = {}

--- lpm.json is what lde.json was called once.
---@param dir string
---@return string
function manifest.pathIn(dir)
	const legacy = path.join(dir, "lpm.json")
	return fs.exists(legacy) and legacy or path.join(dir, "lde.json")
end

--- The manifest spells a dependency's source package name `package`, while the
--- runtime config (install, update, resolve, lockfile merge) reads `name`.
--- Normalize every dependency entry once, on load, so there is a single
--- canonical key downstream. An explicit `name` wins when both are present.
---@param conf lde.Package.Config
local function normalizeDependencyAliases(conf)
	if type(conf) ~= "table" then return end

	for _, deps in pairs({ conf.dependencies, conf.devDependencies }) do
		if type(deps) == "table" then
			for _, dep in pairs(deps) do
				if type(dep) == "table" and dep.package ~= nil then
					-- Decoded tables carry an ordered key slice; plain assignment
					-- would drop `name` and emit `package = null` on re-encode.
					if dep.name == nil then json.addField(dep, "name", dep.package) end
					json.removeField(dep, "package")
				end
			end
		end
	end
end

--- Anyone may have written it, so nothing about it is taken for granted.
---@param content string
---@param file string # For messages.
---@return lde.Package.Config?
---@return string? err
function manifest.decode(content, file)
	const decoded, err = safeJson.decode(content)
	if not decoded then return nil, "Failed to parse " .. file .. ": " .. (err or "") end
	normalizeDependencyAliases(decoded)
	if type(decoded.name) ~= "string" or decoded.name == "" then return nil, "Missing or invalid 'name' in " .. file end

	for _, key in ipairs({ "dependencies", "devDependencies" }) do
		const dependencies = decoded[key]
		if dependencies ~= nil then
			if type(dependencies) ~= "table" then return nil, "Invalid '" .. key .. "' in " .. file end
			for alias, info in pairs(dependencies) do
				if type(info) ~= "table" and type(info) ~= "string" then
					return nil, "Invalid dependency '" .. tostring(alias) .. "' in " .. file
				end
			end
		end
	end
	return Config.new(decoded)
end

return manifest

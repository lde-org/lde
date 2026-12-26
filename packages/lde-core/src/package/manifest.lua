--- Reads lde.json.
const fs = require("fs")
const path = require("path")

const json = require("lde-core.base.json")

const manifest = {}

--- lpm.json is what lde.json was called once.
---@param dir string
---@return string
function manifest.pathIn(dir)
	const legacy = path.join(dir, "lpm.json")
	return fs.exists(legacy) and legacy or path.join(dir, "lde.json")
end

--- What a value has to be: a type of Lua, "strings" for a list of them, or "map" for an object with strings.
---@alias lde.ManifestType "string" | "boolean" | "object" | "strings" | "map"

const FIELDS = { ---@type table<string, lde.ManifestType>
	version = "string", description = "string", license = "string", bin = "string", engine = "string",
	authors = "strings", tags = "strings", trusted = "strings", scripts = "map", features = "object",
	android = "object", ios = "object", web = "object",
}

const ENTRY_FIELDS = { ---@type table<string, lde.ManifestType>
	name = "string", git = "string", branch = "string", commit = "string", path = "string", archive = "string", sha256 = "string",
	luarocks = "string", version = "string", rockspec = "string", features = "strings", optional = "boolean",
}

---@param value unknown
---@param wanted lde.ManifestType
---@return boolean
local function hasType(value, wanted)
	if wanted == "string" or wanted == "boolean" then return type(value) == wanted end
	if type(value) ~= "table" then return false end
	if wanted == "object" then return true end
	for key, item in pairs(value) do
		if type(item) ~= "string" or wanted == "strings" and type(key) ~= "number" then return false end
	end
	return true
end

---@param object table<string, unknown>
---@param fields table<string, lde.ManifestType>
---@return string? wrong
local function checkFields(object, fields)
	for name, wanted in pairs(fields) do
		const value = object[name]
		if value ~= nil and not hasType(value, wanted) then return name end
	end
	return nil
end

---@param dependencies unknown
---@return string? wrong # Name of an entry which is none.
local function checkDependencies(dependencies)
	const entries = json.asObject(dependencies)
	if not entries then return "?" end
	for alias, entry in pairs(entries) do
		if type(entry) == "table" then
			-- lde.json calls it `package`, and everything else `name`.
			const name = entry.package
			if name ~= nil then
				json.setField(entry, "package", nil)
				if entry.name == nil then json.setField(entry, "name", name) end
			end
			const wrong = checkFields(entry, ENTRY_FIELDS)
			if wrong then return alias .. "." .. wrong end
		elseif type(entry) ~= "string" then
			return alias
		end
	end
	return nil
end

--- Anyone may have written it, so nothing about it is taken for granted.
---@param content string
---@param file string # For messages.
---@return lde.Package.Config?
---@return string? err
function manifest.decode(content, file)
	const decoded, err = json.decode(content)
	if not decoded then return nil, "Failed to parse " .. file .. ": " .. (err or "") end
	if type(decoded.name) ~= "string" or decoded.name == "" then return nil, "Missing or invalid 'name' in " .. file end
	for _, key in ipairs({ "dependencies", "devDependencies" }) do
		const wrong = decoded[key] ~= nil and checkDependencies(decoded[key])
		if wrong then return nil, ("Invalid entry '%s' of '%s' in %s"):format(wrong, key, file) end
	end
	const wrong = checkFields(decoded, FIELDS)
	if wrong then return nil, ("Invalid '%s' in %s"):format(wrong, file) end
	return decoded --[[@as lde.Package.Config]]
end

return manifest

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
	return decoded --[[@as lde.Package.Config]]
end

return manifest

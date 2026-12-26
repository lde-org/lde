--- JSON, for all of lde. The package `json` raises errors and has its own idea of what a value is.
const fs = require("fs")
const json = require("json")

const M = {}

--- Reads an object. Anyone may have written it, so it is never trusted.
---@param content string
---@return table<string, unknown>?
---@return string? err
function M.decode(content)
	const isDone, decoded = pcall(json.decode, content)
	if not isDone then return nil, "invalid JSON: " .. tostring(decoded) end
	if type(decoded) ~= "table" then return nil, "expected a JSON object" end
	return decoded
end

---@param file string
---@return table<string, unknown>?
---@return string? err
function M.read(file)
	const content = fs.read(file)
	if not content then return nil, "could not be read" end
	return M.decode(content)
end

--- A decoded value as an object: a table whose keys are all strings.
---@param value unknown
---@return table<string, unknown>?
function M.asObject(value)
	if type(value) ~= "table" then return nil end
	const object = {} ---@type table<string, unknown>
	for key, item in pairs(value) do
		if type(key) ~= "string" then return nil end
		object[key] = item
	end
	return object
end

---@param value unknown
---@return string?
function M.asString(value) return type(value) == "string" and value or nil end

--- What was decoded keeps the order of its keys, so a file somebody wrote by hand changes only where it was
--- changed. Set fields of it with `setField`, as a plain assignment loses that.
---@param value unknown
---@return string
function M.encode(value)
	return json.encode(value --[[@as json.Value]])
end

---@param object {}
---@param name string
---@param value unknown # nil removes it.
function M.setField(object, name, value)
	json.removeField(object, name)
	if value ~= nil then json.addField(object, name, value --[[@as json.Value]]) end
end

return M

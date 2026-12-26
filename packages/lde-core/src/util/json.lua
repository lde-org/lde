--- JSON which others wrote: a package's manifest must never crash lde.
const json = require("json")

const safeJson = {}

--- A decoded JSON value as an object: a table whose keys are all strings. JSON arrays and scalars do not qualify.
---@param value json.Value
---@return table<string, any>?
function safeJson.asObject(value)
	if type(value) ~= "table" then return nil end
	---@type table<string, any>
	local object = {}
	for key, item in pairs(value) do
		if type(key) ~= "string" then return nil end
		object[key] = item
	end
	return object
end

--- Returns nil+message instead of raising (the json parser crashes on some inputs, e.g. \uXXXX escapes) and rejects non-objects; package contents must never crash lde.
---@param content string
---@return table?, string?
function safeJson.decodeJson(content)
	local ok, decoded = pcall(json.decode, content)
	if not ok then
		return nil, "invalid JSON: " .. tostring(decoded)
	end
	if type(decoded) ~= "table" then
		return nil, "expected a JSON object"
	end
	return decoded, nil
end

return safeJson

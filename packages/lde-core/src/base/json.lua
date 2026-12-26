--- JSON, for all of lde. The package `json` raises errors and has its own idea of what a value is.
const buffer = require("string.buffer")
const fs = require("fs")
const json = require("json")

const errors = require("lde-core.base.error")

const M = {}

--- The fields of objects which have an order. All others are written sorted, so that the same values are always the
--- same text.
const orders = setmetatable({}, { __mode = "k" }) ---@type table<{}, string[]>

--- Reads an object. Anyone may have written it, so it is never trusted.
---@param content string
---@return table<string, unknown>?
---@return string? err
function M.decode(content)
	const isDone, decoded = pcall(|| -> json.decode(content):unpack())
	if not isDone then return nil, "invalid JSON: " .. tostring(decoded):gsub("^%[string .-%]:%d+: ", ""):gsub("^.-%.lua:%d+: ", ""):gsub("^json: ", "") end
	if type(decoded) ~= "table" or decoded == json.null then return nil, "expected a JSON object" end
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

---@param object {}
---@return string[]
local function getNames(object)
	const names, seen = {}, {} ---@type string[], table<string, true>
	for _, name in ipairs(orders[object] or {}) do
		if (object --[[@as table<string, unknown>]])[name] ~= nil then
			names[#names + 1] = name
			seen[name] = true
		end
	end
	const others = {} ---@type string[]
	for name in pairs(object --[[@as table<string, unknown>]]) do
		if not seen[name] then others[#others + 1] = name end
	end
	table.sort(others)
	for _, name in ipairs(others) do names[#names + 1] = name end
	return names
end

---@param value json.Scalar
---@return string
local function encodeScalar(value)
	const isDone, text = pcall(json.encode, value)
	-- What the user wrote may be no text at all.
	if not isDone then errors.raise(("%q cannot be saved, as it is no valid UTF-8"):format(tostring(value))) end
	return text
end

---@param out string.buffer
---@param value unknown
---@param indent string # Of the line it starts in.
local function write(out, value, indent)
	if type(value) ~= "table" or value == json.null then
		out:put(encodeScalar(value --[[@as json.Scalar]]))
		return
	end
	const isObject = orders[value] ~= nil or next(value) ~= nil and value[1] == nil
	const inner = indent .. "\t"
	local isFirst = true
	---@param name string?
	---@param item unknown
	local function add(name, item)
		out:put(isFirst and "\n" or ",\n", inner)
		if name then out:put(encodeScalar(name), ": ") end
		write(out, item, inner)
		isFirst = false
	end
	out:put(isObject and "{" or "[")
	if isObject then
		for _, name in ipairs(getNames(value)) do add(name, (value --[[@as table<string, unknown>]])[name]) end
	else
		for _, item in ipairs(value --[[@as unknown[] ]]) do add(nil, item) end
	end
	if not isFirst then out:put("\n", indent) end
	out:put(isObject and "}" or "]")
end

--- An empty table is a list, unless it went through `asOrdered`.
---@param value unknown
---@return string
function M.encode(value)
	const out = buffer.new()
	write(out, value, "")
	return out:put("\n"):tostring()
end

--- Makes a table an object even while it is empty. Its fields are written in the order in which `setField` adds them.
---@generic T
---@param object T
---@return T
function M.asOrdered(object)
	orders[object] = orders[object] or {}
	return object
end

---@param object {}
---@param name string
---@param value unknown # nil removes it.
function M.setField(object, name, value)
	const order = orders[M.asOrdered(object)] or {}
	const fields = object --[[@as table<string, unknown>]]
	if fields[name] == nil and value ~= nil then
		for index = #order, 1, -1 do
			if order[index] == name then table.remove(order, index) end
		end
		order[#order + 1] = name
	end
	fields[name] = value
end

return M

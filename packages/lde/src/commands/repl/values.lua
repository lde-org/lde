--- Shows and searches values of the Lua state in which the repl runs code.
const ansi = require("ansi")

const MAX_DEPTH = 10

const values = {}

--- What lua-sys makes of a table of another state.
---@param value unknown
---@return lua.Table?
local function asTable(value)
	if type(value) ~= "table" then return nil end
	const found = value --[[@as lua.Table]]
	return found._type == "table" and found or nil
end

---@param value unknown
---@param depth integer
---@return string
local function format(value, depth)
	if type(value) == "string" then return ansi.colorize("green", '"' .. value:gsub('"', '\\"') .. '"') end
	const fields = asTable(value)
	if not fields then return ansi.colorize("yellow", tostring(value)) end
	-- A table which contains itself ends here as well.
	if depth == MAX_DEPTH then return ansi.colorize("gray", "{...}") end

	const lines, indent = {}, ("  "):rep(depth + 1) ---@type string[], string
	for key, field in fields:pairs() do
		const name = type(key) == "string" and key or "[" .. tostring(key) .. "]"
		lines[#lines + 1] = indent .. name .. " = " .. format(field, depth + 1)
	end
	if #lines == 0 then return "{}" end
	return "{\n" .. table.concat(lines, ",\n") .. "\n" .. ("  "):rep(depth) .. "}"
end

---@param value unknown
---@return string
function values.format(value) return format(value, 0) end

--- What could come after the text before the cursor.
---@param globals lua.Table
---@param before string
---@return string? rest
function values.complete(globals, before)
	const word = before:match("[%a_][%w_%.]*$")
	if not word then return nil end
	const place, prefix = word:match("^(.-)%.?([^%.]*)$")
	local fields = globals ---@type lua.Table?
	for name in (place or ""):gmatch("[^%.]+") do fields = asTable(fields?.[name]) end
	if not fields or not prefix or (prefix == "" and place == "") then return nil end

	local first ---@type string?
	for name in fields:pairs() do
		if type(name) == "string" and name ~= prefix and name:sub(1, #prefix) == prefix and (not first or name < first) then
			first = name
		end
	end
	return first and first:sub(#prefix + 1)
end

return values

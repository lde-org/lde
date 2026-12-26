--- Finds the names of all packages in the manifest of LuaRocks: the keys of the outermost table. It is 4 MB of
--- Lua, for which patterns or a parser take a hundred times as long.

const OPEN_BRACE, CLOSE_BRACE, BRACKET, EQUALS, SPACE, TAB, UNDERSCORE = 123, 125, 91, 61, 32, 9, 95

---@param byte integer?
---@return boolean
local function isBlank(byte) return byte == SPACE or byte == TAB end

--- For a key like `name = {`.
---@param raw string
---@param from integer
---@return string? name # nil if the value is no table.
---@return integer next
local function readPlainKey(raw, from)
	const _, last = raw:find("^[%w_.-]+", from)
	local at = (last or from) + 1
	const name = raw:sub(from, at - 1)
	while isBlank(raw:byte(at)) do at += 1 end
	if raw:byte(at) ~= EQUALS then return nil, at end
	at += 1
	while isBlank(raw:byte(at)) do at += 1 end
	return raw:byte(at) == OPEN_BRACE and name or nil, at
end

---@param raw string
---@return string[]
local function collectNames(raw)
	const names, seen = {}, {} ---@type string[], table<string, true>
	local depth, at = 0, 1
	while at <= #raw do
		const byte = raw:byte(at) --[[@as integer]]
		local name ---@type string?
		if byte == OPEN_BRACE then
			depth += 1
			at += 1
		elseif byte == CLOSE_BRACE then
			depth -= 1
			at += 1
		elseif depth == 1 and byte == BRACKET then
			-- ["name"] = {
			const close = raw:find('"] = {', at, true)
			if not close then break end
			name = raw:sub(at + 2, close - 1):match("^[%w._-]+$")
			at = close + 5
		elseif depth == 1 and (byte >= 97 and byte <= 122 or byte == UNDERSCORE) then
			name, at = readPlainKey(raw, at)
		else
			at += 1
		end
		if name and not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	return names
end

return collectNames

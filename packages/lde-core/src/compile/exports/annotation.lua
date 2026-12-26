--- Reads `---@export "C" name fn(a: int, b: const char*): double`, and the function below it.
const sea = require("sea")

--- Linking a function with a name of LuaJIT fails, or replaces the one of LuaJIT.
const RESERVED_PREFIXES = { "lua_", "luaL_", "luaJIT_", "lj_", "recff_", "lde_" }
const RESERVED = {} ---@type table<string, true>
for _, library in ipairs({ "base", "bit", "debug", "ffi", "io", "jit", "math", "os", "package", "string", "string_buffer", "table" }) do
	RESERVED["luaopen_" .. library] = true
end

const annotation = {}

---@param text string
---@return string? parameters
---@return string? result
local function splitSignature(text)
	const keyword, parameters, result = text:match("^(%a+)%s*%(([^)]*)%)%s*(.-)$")
	-- "fun" is the word of LuaCATS, and "function" that of Lua.
	if keyword == "fn" or keyword == "fun" or keyword == "function" then return parameters, result end
	return nil
end

---@param text string
---@return string[]?
---@return string? err
local function readParameters(text)
	const types = {} ---@type string[]
	if not text:find("%S") then return types end
	for parameter in (text .. ","):gmatch("([^,]*),") do
		const name, typeName = parameter:match("^%s*([%a_][%w_]*)%s*:%s*([%w_]+%*?)%s*$")
		if not name or not typeName then
			return nil, "invalid parameter '" .. (parameter:match("^%s*(.-)%s*$") or "") .. "' (expected `name: type`)"
		end
		const known = sea.resolveExportType(typeName)
		if not known or known == "void" then
			return nil, "unsupported type '" .. typeName .. "' for parameter '" .. name .. "'"
		end
		types[#types + 1] = known
	end
	return types
end

---@param name string
---@return string? err
local function checkName(name)
	if RESERVED[name] then return "export name '" .. name .. "' is already defined by LuaJIT" end
	for _, prefix in ipairs(RESERVED_PREFIXES) do
		if name:sub(1, #prefix) == prefix then return "export name '" .. name .. "' uses the reserved prefix '" .. prefix .. "'" end
	end
	return nil
end

---@param comment string
---@return boolean
function annotation.isOne(comment) return comment:find("^%-%-%-@export%f[^%w_]") ~= nil end

---@param comment string
---@return sea.Export? # Its name is empty if it is that of the function.
---@return string? err
function annotation.parse(comment)
	const rest = comment:match('^%-%-%-@export%s+"C"%s+(.-)%s*$')
	if not rest then return nil, 'expected `---@export "C" [name] fn(...): type`' end
	-- Without a name, the signature is first. A function called `fn` is `fn fn(...)`.
	local name, parameters, result = "", splitSignature(rest)
	if not parameters then
		const first, signature = rest:match("^([%a_][%w_]*)%s+(.*)$")
		name, parameters, result = first or "", splitSignature(signature or "")
	end
	if not parameters or not result then return nil, "expected a `fn(...)` signature" end

	const types, err = readParameters(parameters)
	if not types then return nil, err end
	const typeName = result == "" and "void" or result:match("^:%s*([%w_]+%*?)$")
	const known = typeName and sea.resolveExportType(typeName)
	if not known then return nil, "unsupported return type '" .. result:gsub("^:%s*", "") .. "'" end
	return { name = name, params = types, ret = known }, checkName(name)
end

--- Reads the function which the annotation is about.
---@param source string
---@param at integer
---@param export sea.Export # Gets its name, if it has none.
---@return string? luaName
---@return integer|string to # The end of the list of parameters, or what is wrong.
function annotation.readFunction(source, at, export)
	const name, parameters, after = source:match("^local%s+function%s+([%a_][%w_]*)%s*%(([^)]*)%)()", at)
	if not name then return nil, "---@export must be directly followed by a `local function name(...)` declaration" end
	if parameters:find("...", 1, true) then return nil, "exported function '" .. name .. "' cannot be variadic" end
	const count = select(2, parameters:gsub("[%a_][%w_]*", ""))
	if count ~= #export.params then
		return nil, ("exported function '%s' takes %d parameters but its ---@export declares %d"):format(name, count, #export.params)
	end
	if export.name == "" then export.name = name end
	const err = checkName(export.name)
	if err then return nil, err end
	return name, after - 1
end

return annotation

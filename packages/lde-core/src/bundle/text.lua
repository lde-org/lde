--- Writes modules as one Lua file, which loads each of them when it is required.
const Buffer = require("string.buffer")

const modules = require("lde-core.bundle.modules")

--- A bundle has no other files, so it writes the native libraries beside itself, where `package.cpath` finds them.
--- One that is there already is left alone, as another process may have loaded it. A new one replaces it as a whole.
const UNPACK = [==[
do
	local separator = package.config:sub(1, 1)
	local place = (debug.getinfo(1, "S").source or ""):gsub("^@", ""):match("^(.*)[/\\]") or "."
	local dir = place .. separator .. ".lde-native"
	local function makeDir(name)
		os.execute((separator == "/" and "mkdir -p \"" or "mkdir \"") .. name .. "\"")
	end
	local function read(name)
		local file = io.open(name, "rb")
		local content = file and file:read("*a")
		if file then file:close() end
		return content
	end
	makeDir(dir)
	for name, content in pairs(native) do
		local file = dir .. separator .. name:gsub("/", separator)
		if read(file) ~= content then
			makeDir(file:match("^(.*)[/\\]"))
			local new = assert(io.open(file .. ".tmp", "wb"))
			new:write(content)
			new:close()
			if not os.rename(file .. ".tmp", file) then
				os.remove(file)
				assert(os.rename(file .. ".tmp", file))
			end
		end
	end
	for _, extension in ipairs({ "dylib", "dll", "so" }) do
		package.cpath = dir .. separator .. "?." .. extension .. ";" .. package.cpath
	end
end
]==]

--- Loads a module when it is wanted. `require` gets the module itself and no function which calls it, as some programs look
--- for one and give it another environment. The program around this one may be a bundle as well.
const FINDER = [[
local modules, around = {}, (getmetatable(package.preload) or {}).__index
setmetatable(package.preload, { __index = function(preload, name)
	local load = modules[name]
	if load then return load() end
	return around and around(preload, name)
end })
]]

const ESCAPES = {} ---@type table<string, string>
for byte = 0, 255 do ESCAPES[string.char(byte)] = ("\\x%02x"):format(byte) end
ESCAPES["\n"], ESCAPES["\t"], ESCAPES['"'], ESCAPES["\\"] = "\\n", "\\t", '\\"', "\\\\"

--- As a Lua string on one line. A long string would change "\r\n".
---@param content string
---@return string
local function quote(content)
	return '"' .. content:gsub('[%z\1-\31"\\\127-\255]', ESCAPES) .. '"'
end

---@param into string.buffer
---@param native table<string, string>
local function addNative(into, native)
	const names = {} ---@type string[]
	for name in pairs(native) do names[#names + 1] = name end
	if #names == 0 then return end
	table.sort(names)
	into:put("local native = {\n")
	for _, name in ipairs(names) do into:put("\t[", quote(name), "] = ", quote(assert(native[name])), ",\n") end
	into:put("}\n", UNPACK)
end

---@param into string.buffer
---@param module lde.bundle.Module
---@param isBytecode boolean
local function addModule(into, module, isBytecode)
	const code = quote(isBytecode and modules.compile(module) or module.source)
	into:put("modules[", quote(module.name), "] = function() return assert(load(", code, ", ", quote("@" .. module.name), ")) end\n")
	for _, alias in ipairs(module.aliases) do into:put("modules[", quote(alias), "] = modules[", quote(module.name), "]\n") end
end

---@param main string
---@param list lde.bundle.Module[]
---@param native table<string, string> # Content of the native libraries, by path below `package.cpath`.
---@param isBytecode boolean
---@return string
local function write(main, list, native, isBytecode)
	const text = Buffer.new()
	addNative(text, native)
	text:put(FINDER)
	for _, module in ipairs(list) do addModule(text, module, isBytecode) end
	-- A native library which is there already gives way to a module of the same name.
	text:put("for name in pairs(modules) do package.preload[name] = nil end\n")
	text:put("package.preload[", quote(main), "] = modules[", quote(main), "]()\n")
	-- A thread of a program may want only its modules.
	text:put('if rawget(_G, "LDE_PRELOAD_ONLY") then return end\n', "return package.preload[", quote(main), "](...)\n")
	const source = text:tostring()
	if not isBytecode then return source end
	-- Without its name, as LuaJIT then takes the one of the file. The native libraries are beside that.
	return string.dump(assert(loadstring(source, main)), true)
end

return write

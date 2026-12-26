--- The backend `command`: the rockspec has the commands to run.
const env = require("env")
const path = require("path")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")
const toolchain = require("lde-core.native.toolchain")

--- Splits at spaces which are not in double quotes.
---@param command string
---@return string[]
local function split(command)
	const words = {} ---@type string[]
	local word ---@type string?
	local isQuoted = false
	for character in command:gmatch(".") do
		if character == '"' then
			isQuoted = not isQuoted
			word = word or ""
		elseif character == " " and not isQuoted then
			words[#words + 1] = word
			word = nil
		else
			word = (word or "") .. character
		end
	end
	words[#words + 1] = word
	return words
end

--- Commands get all variables in their environment too, as with LuaRocks. The paths are those of the system, as it is
--- not make that reads them.
---@param rockContext lde.build.RockContext
---@return table<string, string>
local function getVariables(rockContext)
	const variables = context.getEnvironment()
	for name, value in pairs(rockContext.variables) do variables[name] = value end
	variables.LUA = env.execPath() or "lua"
	variables.LUA_INCDIR = path.join(rockContext.luajitDir, "include")
	variables.LUA_LIBDIR = path.join(rockContext.luajitDir, "lib")
	for _, name in ipairs({ "LIBDIR", "LUADIR", "PREFIX" }) do variables[name] = rockContext.modulesDir end
	variables.CC, variables.LD = toolchain.getCCCommand(), toolchain.getCCCommand()
	variables.MAKE = toolchain.getMakeBin()
	variables.LIB_EXTENSION = jit.os == "Windows" and "dll" or "so"
	variables.OBJ_EXTENSION = "o"
	return variables
end

---@param rockContext lde.build.RockContext
---@param command string?
---@param variables table<string, string>
---@return string? err
local function run(rockContext, command, variables)
	if not command or command == "" then return nil end
	const args = split(context.expand(command, variables))
	const program = table.remove(args, 1)
	if not program then return "empty command" end
	-- $(LUA) is lde, which has to behave like Lua here.
	if program == variables.LUA then table.insert(args, 1, "--lua") end
	return execute(rockContext.dir, program, args, variables)
end

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		const variables = getVariables(rockContext)
		local err = run(rockContext, rockContext.build.build_command, variables)
		if err then return nil, "build_command failed: " .. err end
		err = run(rockContext, rockContext.build.install_command, variables)
		if err then return nil, "install_command failed: " .. err end
		return true
	end,
}

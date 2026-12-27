--- The backend `command`: the rockspec has the commands to run.
const path = require("path")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")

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

--- The paths are those of the system, as it is not make that reads them.
---@param rockContext lde.build.RockContext
---@param into table<string, string>
---@return table<string, string>
local function withSystemPaths(rockContext, into)
	into.LUA_INCDIR = path.join(rockContext.luajitDir, "include")
	into.LUA_LIBDIR = path.join(rockContext.luajitDir, "lib")
	return into
end

--- LuaRocks gives the command to a shell. On Windows, that would be cmd.exe, which hardly any of them is written for.
---@param rockContext lde.build.RockContext
---@param command string?
---@return string? err
local function run(rockContext, command)
	if not command or command == "" then return nil end
	const variables = withSystemPaths(rockContext, context.getBuildEnvironment(rockContext))
	const expanded = context.expand(command, setmetatable(withSystemPaths(rockContext, {}), { __index = rockContext.variables }))
	if jit.os ~= "Windows" then return execute(rockContext, "sh", { "-c", expanded }, variables, { what = "run shell commands" }) end
	const args = split(expanded)
	const program = table.remove(args, 1)
	if not program then return "empty command" end
	-- $(LUA) is lde, which has to behave like Lua here.
	if program == variables.LUA then table.insert(args, 1, "--lua") end
	return execute(rockContext, program, args, variables)
end

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		const err = run(rockContext, rockContext.build.build_command)
		if err then return nil, "build_command failed: " .. err end
		const installError = run(rockContext, rockContext.build.install_command)
		if installError then return nil, "install_command failed: " .. installError end
		return true
	end,
}

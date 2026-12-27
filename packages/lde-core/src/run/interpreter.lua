--- `lde --lua`: lde as a plain Lua interpreter. Test suites which look for a `lua` get this one.
const env = require("env")
const fs = require("fs")

const createState = require("lde-core.run.state")

--- Set by the scripts called `lua` which lead here, to their own path.
const VARIABLE = "LDE_LUA"

--- Without a prompt library, as it runs in the state of the program.
const REPL = [[
	while true do
		io.write("> ")
		io.flush()
		local line = io.read()
		if not line then break end
		local run, err = loadstring((line:gsub("^=", "return ")))
		if run then
			local _, result = pcall(run)
			if result ~= nil then print(tostring(result)) end
		else
			print(tostring(err))
		end
	end
]]

---@class lde.run.CommandLine
---@field code string[] # Each `-e`.
---@field script string?
---@field isInteractive boolean
---@field args string[] # Of the script, which is args[0]. What was before it on the command line has negative numbers.

---@param args string[]
---@return lde.run.CommandLine?
---@return string? err
local function parse(args)
	const code = {} ---@type string[]
	local index = 1
	while args[index] == "-e" do
		const chunk = args[index + 1]
		if not chunk then return nil, "no code given for -e" end
		code[#code + 1] = chunk
		index += 2
	end
	const isInteractive = args[index] == "-i"
	const script = not isInteractive and args[index] or nil
	if not script and not isInteractive and #code == 0 then return nil, "no script or -e chunk given after --lua" end
	const all = { [0] = script or "-e", unpack(args, index + 1) } ---@type string[]
	for before = 1, index - 1 do all[before - index] = args[before] end
	-- The first of them is how to start another Lua: test suites do that.
	const program = env.var(VARIABLE)
	if program then
		all[-index] = program
	else
		all[-index], all[-index - 1] = "--lua", env.execPath()
	end
	return { code = code, script = script, isInteractive = isInteractive, args = all }
end

--- All of it runs in one state, so that a script finds what the code of a `-e` left behind.
---@param args string[] # What comes after `--lua`.
---@param options lde.ExecuteOptions?
---@return boolean isDone
---@return unknown result # What the last chunk returned, or the error.
local function interpret(args, options)
	const line, parseError = parse(args)
	if not line then return false, parseError end
	const source = line.script and fs.read(line.script)
	if line.script and not source then return false, "Failed to read " .. line.script end

	const state, _, cleanup = createState({ args = line.args, cwd = options?.cwd })
	const isDone, result = pcall(function()
		local value ---@type unknown
		for _index, code in ipairs(line.code) do value = state:eval(code, "-e") end
		if source then value = state:load(source, "@" .. (line.script or "")):eval(unpack(line.args)) end
		if line.isInteractive then state:eval(REPL, "@repl") end
		return value
	end)
	state:close()
	cleanup()
	return isDone, result
end

return interpret

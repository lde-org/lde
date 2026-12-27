--- Runs Lua code in a state of its own.
const path = require("path")
const fs = require("fs")

const createState = require("lde-core.run.state")
const interpret = require("lde-core.run.interpreter")
const teal = require("lde-core.language.teal")

---@param source string
---@param chunkName string
---@param args string[] # With args[0].
---@param options lde.ExecuteOptions
---@return boolean isDone
---@return unknown result # What the program returned, or the error.
local function execute(source, chunkName, args, options)
	const state, _, cleanup = createState({
		args = args,
		cwd = options.cwd,
		env = options.env,
		packagePath = options.packagePath,
		packageCPath = options.packageCPath,
		globals = options.globals,
	})
	local isDone, result ---@type boolean, unknown
	if options.profiling then
		isDone, result = require("lde-core.run.profiling").run(state, source, chunkName, args, options.cwd, options.profiling)
	else
		const chunk = state:load(source, chunkName)
		isDone, result = pcall(|| -> chunk:eval(unpack(args)))
	end
	state:close()
	cleanup()
	return isDone, result
end

--- Reads a program. Teal is compiled.
---@param file string
---@return string? source
---@return string? err
local function readCompiledFile(file)
	if teal.isSource(file) then
		const code, err = teal.compileFile(file)
		if not code then return nil, "Failed to compile " .. file .. ":\n" .. (err or "unknown error") end
		return code
	end
	const source = fs.read(file)
	if not source then return nil, "Failed to read " .. file end
	return source
end

---@param file string # Relative to `cwd`, if there is one.
---@param options lde.ExecuteOptions?
---@return boolean isDone
---@return unknown result
local function executeFile(file, options)
	const settings = options or {} ---@type lde.ExecuteOptions
	const place = settings.cwd and path.resolve(settings.cwd, file) or file
	const source, err = readCompiledFile(place)
	if not source then return false, err end
	-- With the "@", errors say path:line.
	return execute(source, "@" .. place, { [-1] = settings.luaProgram, [0] = place, unpack(settings.args or {}) }, settings)
end

---@param code string
---@param options lde.ExecuteOptions?
---@return boolean isDone
---@return unknown result
local function executeString(code, options)
	const settings = options or {} ---@type lde.ExecuteOptions
	return execute(code, "-e", { [0] = "-e", unpack(settings.args or {}) }, settings)
end

return {
	createState = createState,
	executeFile = executeFile,
	executeString = executeString,
	executeLuaCLI = interpret,
	readCompiledFile = readCompiledFile,
}

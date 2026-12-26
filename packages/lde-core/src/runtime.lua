const lua  = require("lua-sys")
local env  = require("env")
const fs   = require("fs")
const path = require("path")
const teal = require("lde-core.teal")

---@class lde.ExecuteOptions
---@field env          table<string, string>?
---@field args         string[]?  # positional args; args[0] is arg[0] (chunk name / script path)
---@field globals      table<string, any>?
---@field packagePath  string?
---@field packageCPath string?
---@field preload      table<string, function>?  modules injected into package.loaded before execution
---@field cwd          string?
---@field profiling    lde.ProfilingOptions?

--- Single source of truth for the guest environment; callers keep the state open to drive it (eval chunks, a REPL loop, ...). Call cleanup() to restore the host cwd/env and state:close() to free the guest.
---@param opts lde.ExecuteOptions?
---@return lua.State state
---@return lua.Table g      # live proxy of the guest globals
---@return fun()     cleanup # restores cwd and env vars on the host
local function createState(opts)
	opts = opts or {}

	-- Change cwd on the host process (guest inherits the same OS environment)
	local oldCwd
	const here = opts.cwd
	if here then
		oldCwd = env.cwd()
		env.chdir(here --[[@as string]])
	end

	const oldEnvVars = {} ---@type table<string, string|false>
	if opts.env then
		for k, v in pairs(opts.env) do
			oldEnvVars[k] = env.var(k) or false
			env.set(k, v)
		end
	end

	local function cleanup()
		-- One that was not set before is `false` here, and taken away again.
		for k, v in pairs(oldEnvVars) do env.set(k, v ? v : nil) end
		if oldCwd then env.chdir(oldCwd) end
	end

	local state = lua.new()
	local g     = state:globals() --[[@as { package: { path: string?, cpath: string?, loaded: table<string, any> }, arg: any }]]

	const pkg = g.package
	if opts.packagePath  then pkg.path  = opts.packagePath  end
	if opts.packageCPath then pkg.cpath = opts.packageCPath end

	-- Injected into package.loaded (not as loaders) so require() returns them immediately with no cross-boundary callback.
	if opts.preload then
		const loaded = pkg.loaded
		for modname, loader in pairs(opts.preload) do
			if type(loader) == "function" then
				loaded[modname] = loader()
			end
		end
	end

	-- toLua handles all types, including plain host tables.
	if opts.globals then
		for k, v in pairs(opts.globals) do
			if v ~= nil then g[k] = v end
		end
	end

	local args   = opts.args or {}
	const argTbl = state:table()
	argTbl[0]   = args[0] or "?"
	for i, v in ipairs(args) do argTbl[i] = v end
	g.arg = argTbl

	return state, g, cleanup
end

---@param source    string  Lua source code to run
---@param chunkName string  Label shown in error traces
---@param opts      lde.ExecuteOptions?
---@return boolean ok
---@return any result  # what the program returned, or the error
local function executeSource(source, chunkName, opts)
	opts = opts or {}
	local args = opts.args or {}
	-- Callers that run a file pre-set arg[0] to the plain path so the "@"-prefixed chunk name (which LuaJIT needs for path:line errors) doesn't leak into arg[0].
	if args[0] == nil then
		args = { [0] = chunkName, unpack(args) }
	end

	local state, _, cleanup = createState({
		args = args,
		cwd = opts.cwd,
		env = opts.env,
		packagePath = opts.packagePath,
		packageCPath = opts.packageCPath,
		preload = opts.preload,
		globals = opts.globals,
	})

	local ok, result
	if opts.profiling then
		ok, result = require("lde-core.profiling").run(state, source, chunkName, args, opts.cwd, opts.profiling)
	else
		const chunk = state:load(source, chunkName)
		ok, result = pcall(chunk.eval, chunk, unpack(args))
	end

	state:close()
	cleanup()

	return ok, result
end

--- Shared by executeFile and the --hot/--watch driver so both re-read the entry point identically on every run.
---@param filePath string
---@return string? source
---@return string? err
local function readCompiledFile(filePath)
	local source, err = fs.read(filePath)
	if not source then
		return nil, "Failed to read " .. filePath .. ": " .. (err or "unknown error")
	end
	if filePath:match("%.tl$") and not filePath:match("%.d%.tl$") then
		local code, cerr = teal:compileFile(filePath)
		if not code then
			return nil, "Failed to compile " .. filePath .. ":\n" .. (cerr or "unknown error")
		end
		return code, nil
	end
	return source, nil
end

---@param scriptPath string
---@param opts lde.ExecuteOptions?
local function executeFile(scriptPath, opts)
	opts = opts or {}
	-- Resolve relative paths against opts.cwd first so callers can pass e.g. "./scripts/foo.lua" with a cwd override.
	local resolvedPath = scriptPath
	if opts.cwd and not path.isAbsolute(scriptPath) then
		resolvedPath = path.join(opts.cwd, scriptPath)
	end
	local source, err = readCompiledFile(resolvedPath)
	if not source then return false, err end
	-- The "@" chunk label makes LuaJIT report file-backed errors as path:line:msg; a bare path would render as [string "<path>"] with the truncated source text.
	local args = opts.args or {}
	opts.args = { [0] = resolvedPath, unpack(args) }
	return executeSource(source, "@" .. resolvedPath, opts)
end

---@param code string
---@param opts lde.ExecuteOptions?
local function executeString(code, opts)
	return executeSource(code, "-e", opts)
end

--- Test harnesses use the lde binary as their Lua interpreter and depend on these
--- semantics: a prelude `-e` chunk (e.g. luacov's runner) runs before the script in
--- the same state, with a rebuilt arg table (arg[0] = script).
---@param args string[] # the command line after `--lua`
---@param opts lde.ExecuteOptions?
---@return boolean ok
---@return any err
local function executeLuaCLI(args, opts)
	opts = opts or {}

	const eChunks = {}
	local i = 1
	while args[i] == "-e" do
		i += 1
		if args[i] == nil then
			return false, "no code given for -e"
		end
		eChunks[#eChunks + 1] = args[i]
		i += 1
	end
	---@type string?
	local script = args[i]
	local scriptArgs = {}
	for j = i + 1, #args do scriptArgs[#scriptArgs + 1] = args[j] end
	const interactive = script == "-i"
	if interactive then script = nil end
	if not script and #eChunks == 0 and not interactive then
		return false, "no script or -e chunk given after --lua"
	end

	scriptArgs[0] = script or "-e"
	local state, _, cleanup = createState({
		args = scriptArgs,
		cwd = opts.cwd,
		env = opts.env,
		packagePath = opts.packagePath,
		packageCPath = opts.packageCPath,
	})

	local ok, r = true, nil
	for _, code in ipairs(eChunks) do
		local chunk, err = state:load(code, "-e")
		if not chunk then
			ok, r = false, err
			break
		end
		ok, r = pcall(chunk.eval, chunk)
		if not ok then break end
	end

	if ok and interactive then
		local repl, err = state:load([[
			while true do
				io.write("> ")
				io.flush()
				local line = io.read()
				if not line then break end
				local chunk = line:match("^=(.*)$")
				if chunk then chunk = "return " .. chunk else chunk = line end
				local f, err = loadstring(chunk)
				if f then
					local pok, a = pcall(f)
					if not pok then print(tostring(a))
					elseif a ~= nil then print(tostring(a)) end
				else
					print(tostring(err))
				end
			end
		]], "@repl")
		if not repl then
			ok, r = false, err
		else
			ok, r = pcall(repl.eval, repl)
		end
	elseif ok and script then
		local source, err = fs.read(script --[[@as string]])
		if not source then
			ok, r = false, "Failed to read " .. script .. ": " .. (err or "unknown error")
		else
			local chunk, lerr = state:load(source, "@" .. script)
			if not chunk then
				ok, r = false, lerr
			else
				ok, r = pcall(chunk.eval, chunk, unpack(scriptArgs))
			end
		end
	end

	state:close()
	cleanup()
	return ok, r
end

return {
	createState     = createState,
	executeFile     = executeFile,
	executeString   = executeString,
	executeLuaCLI   = executeLuaCLI,
	readCompiledFile = readCompiledFile,
}

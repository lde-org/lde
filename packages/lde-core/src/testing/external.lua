--- Tests of a rockspec package. Its `test` section says what runs them: busted, a command, or a backend
--- from a rock. They print their results themselves, lde learns only whether they passed.
const fs = require("fs")
const path = require("path")
const env = require("env")
const ffi = require("ffi")
const process = require("process")
const rocked = require("rocked")

const install = require("lde-core.install")
const shell = require("lde-core.run.script")
const addRockspecDependencies = require("lde-core.package.rock-dependencies")
const dirs = require("lde-core.home.dirs")
const toolchain = require("lde-core.native.toolchain")
const verbosity = require("lde-core.base.verbosity")

--- Prepares the `$(LUA)` expansion and a mock `lua` install at ~/.lde/lua: a bare `lua`
--- on PATH resolves to lde running as a plain interpreter (honoring LUA_PATH/LUA_CPATH),
--- and include//lib/ come from LuaJIT so C rocks can build against it.
local function ensureMockLuaDir()
	local luaDir = path.join(dirs.getDir(), "lua")
	if not fs.isdir(luaDir) then fs.mkdir(luaDir) end

	const ldeBin = assert(env.execPath(), "no executable path")
	fs.delete(path.join(luaDir, "run-e.lua"))

	-- $(LUA) is the lde binary itself with --lua: no shell has to run a wrapper
	-- script, so the same expansion works in sh, cmd.exe and a direct exec alike.
	-- A bare `lua` (some harnesses shell out to one) still needs a real executable
	-- on PATH, which keeps the mock install in the platform's native shape.
	const scriptPath = path.join(luaDir, "lua")
	fs.write(scriptPath, "#!" .. toolchain.getShellPath() .. "\n"
		.. "exec '" .. ldeBin .. "' --lua \"$@\"\n")
	if jit.os == "Windows" then
		fs.write(path.join(luaDir, "lua.cmd"), '@"' .. ldeBin .. '" --lua %*\r\n')
	else
		fs.chmod(scriptPath, tonumber("755", 8))
	end
	local luaBin = '"' .. ldeBin .. '" --lua'

	local jitTree = assert(require("lde-core.native.builder").get():getLuajitPath())
	for _, sub in ipairs({ "include", "lib" }) do
		const link = path.join(luaDir, sub)
		if fs.exists(link) and not fs.islink(link) then
			fs.delete(link)
		end
		if not fs.exists(link) then
			fs.mklink(path.join(jitTree, sub), link)
		end
	end

	return luaDir, luaBin
end

--- The test backend a rockspec uses: `test.type` when named, else LuaRocks'
--- detection order (a `.busted` file, then `test.lua`).
---@param spec rocked.raw.Output
---@param dir string
---@return string? testType
---@return string? err
local function detectTestType(spec, dir)
	const declared = spec.test?.type
	if declared then return declared end
	if fs.exists(path.join(dir, ".busted")) then return "busted" end
	if fs.exists(path.join(dir, "test.lua")) then return "command" end
	return nil, "could not detect test type -- no test suite for " .. (spec.package or "?")
end

--- Per-platform test flags override the base list; `$(LUA)`/`$(LUA_DIR)` point at
--- the mock Lua install so harnesses that shell out to the interpreter work.
---@param testSpec rocked.raw.Test?
---@param luaBin string
---@param luaDir string
---@return string[]
local function testFlags(testSpec, luaBin, luaDir)
	const platform = ffi.os == "Windows" and "windows" or "unix"
	local raw
	if testSpec then
		const platSpec = testSpec.platforms?.[platform]
		if platSpec and platSpec.flags then raw = platSpec.flags
		elseif testSpec.flags then raw = testSpec.flags end
	end
	const flags = {}
	for _, flag in ipairs(raw or {}) do
		flags[#flags + 1] = flag:gsub("%$%(LUA%)", luaBin):gsub("%$%(LUA_DIR%)", luaDir)
	end
	return flags
end

--- LuaRocks' built-in `command` backend: run `test.script` through the
--- interpreter, or `test.command` as a shell command line, with the rockspec's
--- flags appended (LuaRocks inserts flags ahead of the CLI args).
---@param package lde.Package
---@param testSpec rocked.raw.Test?
---@param flags string[]
---@param luaBin string
---@param luaDir string
---@param luaPath string
---@param luaCPath string
---@return lde.TestResults
local function runCommandTests(package, testSpec, flags, luaBin, luaDir, luaPath, luaCPath)
	---@param message string
	local function failure(message)
		return {
			package = package, files = {}, total = 1, failures = 1, skipped = 0, error = message,
		}
	end

	-- Harnesses spell the interpreter either as $(LUA) or as a bare `lua`; both
	-- must point at the mock install, which is also put on PATH for the latter.
	---@param text string
	local function subst(text)
		local out = text:gsub("%$%(LUA%)", luaBin):gsub("%$%(LUA_DIR%)", luaDir)
		for key, value in pairs(package.rock?.spec?.variables or {}) do
			if type(key) == "string" and type(value) == "string" then
				out = out:gsub("%$%(" .. key .. "%)", value)
			end
		end
		return out
	end

	const childEnv = { LUA_PATH = luaPath, LUA_CPATH = luaCPath }
	if luaDir ~= "" then
		-- The PATH *list* separator, not path.separator (the directory one): a
		-- platform whose PATH is a single entry (Termux) leaves the child unable to
		-- resolve even `sh` when the two are joined with `/`.
		childEnv.PATH = luaDir .. (jit.os == "Windows" and ";" or ":") .. (env.var("PATH") or "")
	end
	local exitCode
	local failedCommand ---@type string?
	local script = testSpec?.script
	const command = testSpec?.command
	if script == nil and command == nil then
		-- Detected from test.lua, or an empty test section.
		script = "test.lua"
	end

	if script ~= nil then
		if type(script) ~= "string" then return failure("Malformed rockspec: 'script' expects a string") end
		script = subst(script)
		if not fs.exists(path.join(package.dir, script)) then
			return failure("Test script " .. script .. " does not exist")
		end
		const argv = { "--lua", script }
		for _, flag in ipairs(flags) do argv[#argv + 1] = flag end
		-- The binary itself, so no wrapper script (and no shebang) is in the way.
		const luaExec = assert(env.execPath(), "no executable path")
		exitCode = process.exec(luaExec, argv, { cwd = package.dir, env = childEnv, stdout = "inherit", stderr = "inherit" })
	else
		if type(command) ~= "string" then return failure("Malformed rockspec: 'command' expects a string") end
		local _, _, isCmd = toolchain.getScriptShell()
		local cmdLine = subst(command)
		for _, flag in ipairs(flags) do
			cmdLine = cmdLine .. " " .. shell.quote(flag, isCmd)
		end
		-- cmd.exe re-parses the line with its own quote rules: the helper wraps
		-- it so /c cannot strip the quotes around the executable path.
		const shellBin, shellArgs, isCmdShell = toolchain.getShellExec(cmdLine)
		const opts = { cwd = package.dir, env = childEnv, stdout = "inherit", stderr = "inherit" }
		if isCmdShell then opts.unsafe = true end
		exitCode = process.exec(shellBin, shellArgs, opts)
		if exitCode ~= 0 then
			-- A command that could not start leaves no output, so say which one it was.
			failedCommand = cmdLine
		end
	end

	const failed = exitCode ~= 0
	return {
		package  = package,
		files    = {},
		total    = failed and 1 or 0,
		failures = failed and 1 or 0,
		skipped  = 0,
		external = true,
		exitCode = exitCode,
		command  = failedCommand,
	}
end

--- A `luarocks.test.<type>` backend from its `luarocks-test-<type>` rock, run in
--- the isolated sandbox with the luarocks.* polyfills.
---@param package lde.Package
---@param spec rocked.raw.Output
---@param testType string
---@param filters string[]?
---@param flags string[]
---@param luaBin string
---@param luaDir string
---@param luaPath string
---@param luaCPath string
---@return lde.TestResults
local function runCustomTests(package, spec, testType, filters, flags, luaBin, luaDir, luaPath, luaCPath)
	local args = {}
	for _, flag in ipairs(flags) do args[#args + 1] = flag end
	for _, filter in ipairs(filters or {}) do args[#args + 1] = filter end

	const prevDir = env.cwd()
	env.chdir(package.dir)
	const ok, err = rocked.runTestBackend(testType, spec, args, {
		cwd = package.dir,
		libDir = package:getModulesDir(),
		packagePath = luaPath,
		cpath = luaCPath,
		luaBin = luaBin,
		luaDir = luaDir,
	})
	env.chdir(prevDir)

	return {
		package  = package,
		files    = {},
		total    = ok and 0 or 1,
		failures = ok and 0 or 1,
		skipped  = 0,
		external = true,
		exitCode = ok and 0 or 1,
		error    = ok ? nil : ("test backend 'luarocks.test." .. testType .. "' failed: " .. tostring(err)),
	}
end

--- Runs a rockspec package's suite. The rockspec's `test` section picks a backend:
--- `busted` and `command` are built in, anything else is `luarocks.test.<type>` from
--- its `luarocks-test-<type>` rock (the same shape as custom build backends).
---@param package  lde.Package
---@param filters  string[]? # extra args passed through to the test runner
---@param coverage boolean? # --coverage: run busted under luacov, which prints its own report
---@return lde.TestResults
local function runRockspecTests(package, filters, coverage)
	const spec = package.rock?.spec
	if not spec then
		return { package = package, files = {}, total = 0, failures = 0, skipped = 0, error = "no rockspec data" }
	end
	const testSpec = spec.test

	local testType, typeErr = detectTestType(spec, package.dir)
	if not testType then
		return { package = package, files = {}, total = 0, failures = 0, skipped = 0, error = typeErr }
	end ---@cast testType string

	-- test_dependencies plus whatever the backend itself needs: busted/luacov are
	-- rocks, and a custom type is provided by luarocks-test-<type>.
	local testDeps = {}
	if testType == "busted" then testDeps.busted = { luarocks = "busted" } end
	if coverage then testDeps.luacov = { luarocks = "luacov" } end
	-- A custom backend arrives through the rockspec's test_dependencies (its
	-- luarocks-test-<type> rock), exactly as LuaRocks expects.
	addRockspecDependencies(testDeps, spec.test_dependencies or {})
	local luaDir, luaBin
	verbosity.quietly(function() install.dependencies(package, testDeps, package.dir) end)
	luaDir, luaBin = ensureMockLuaDir()
	const flags = testFlags(testSpec, luaBin, luaDir)

	const modulesDir = package:getModulesDir()
	const soExt = ffi.os == "Windows" and "?.dll" or "?.so"
	-- cwd=package root (busted reads `.busted`, harnesses use relative paths);
	-- `;;` keeps the default paths so src/ and spec/ stay reachable.
	const luaPath = path.join(modulesDir, "?.lua") .. ";" .. path.join(modulesDir, "?", "init.lua") .. ";;"
	const luaCPath = path.join(modulesDir, soExt) .. ";;"

	if testType == "command" then
		return runCommandTests(package, testSpec, flags, luaBin, luaDir, luaPath, luaCPath)
	end
	if testType ~= "busted" then
		return runCustomTests(package, spec, testType, filters, flags, luaBin, luaDir, luaPath, luaCPath)
	end

	const ldeBin = assert(env.execPath(), "no executable path")
	local bustedBin = path.join(modulesDir, "busted", "busted")
	if not fs.exists(bustedBin) then
		return {
			package = package, files = {}, total = 0, failures = 0, skipped = 0,
			error = "busted was installed but its runner was not found at " .. bustedBin,
		}
	end

	-- busted's traceback walk skips frames in its own module dir and crashes when the entry is target/busted/busted, so run a copy from outside that dir.
	local cliEntry = bustedBin
	const cliSource = fs.read(bustedBin)
	if cliSource then
		cliEntry = path.join(modulesDir, "busted-cli.lua")
		if fs.read(cliEntry) ~= cliSource then
			fs.write(cliEntry, cliSource)
		end
	end

	local runArgs = { cliEntry }
	if coverage then
		runArgs[#runArgs + 1] = "--coverage"
	end
	for _, flag in ipairs(flags) do
		runArgs[#runArgs + 1] = flag
	end
	for _, filter in ipairs(filters or {}) do
		runArgs[#runArgs + 1] = filter
	end

	local exitCode = process.exec(ldeBin, { "--lua", unpack(runArgs) }, {
		cwd = package.dir,
		env = { LUA_PATH = luaPath, LUA_CPATH = luaCPath },
		stdout = "inherit",
		stderr = "inherit",
	})

	local coverageSummary ---@type string?
	-- luacov only collects stats (runreport defaults to false), so run its CLI afterwards to turn luacov.stats.out into the report.
	if coverage then
		const luacovCli = path.join(modulesDir, "luacov", "luacov")
		if fs.exists(luacovCli) then
			process.exec(ldeBin, { "--lua", luacovCli }, {
				cwd = package.dir,
				env = { LUA_PATH = luaPath, LUA_CPATH = luaCPath },
				stdout = "inherit",
				stderr = "inherit",
			})
			const reportPath = path.join(package.dir, "luacov.report.out")
			local report = fs.read(reportPath)
			if report then
				const summaryAt = report:find("\nSummary", 1, true)
				if summaryAt then coverageSummary = report:sub(summaryAt + 2) end
			end
		end
	end

	-- Counts are derived from busted's exit code; external marks results from an external runner.
	const failed = exitCode ~= 0
	return {
		package  = package,
		files    = {},
		total    = failed ? 1 : 0,
		failures = failed ? 1 : 0,
		skipped  = 0,
		external = true,
		coverageRan = coverage,
		coverageSummary = coverageSummary,
		exitCode = exitCode,
	}
end

return runRockspecTests

const fs             = require("fs")
const path           = require("path")
local env            = require("env")
const ffi            = require("ffi")
const json           = require("json")
local lua            = require("lua-sys")
const process        = require("process")
local ansi           = require("ansi")
const ldetest        = require("lde-test.test")
const addRockspecDependencies = require("lde-core.rocks.dependencies")
const coverageModule = require("lde-core.coverage")
const teal           = require("lde-core.teal")
const verbosity = require("lde-core.verbosity")
const dirs = require("lde-core.global.dirs")
const toolchain = require("lde-core.global.toolchain")
const Package = require("lde-core.package")
const rocked         = require("rocked")
const childPool      = require("lde-core.util.childpool")
const stamp          = require("lde-core.util.stamp")

---@class lde.TestFileResult
---@field file    string
---@field results lde.test.Result[]
---@field error   string?

---@class lde.TestResults
---@field package  lde.Package
---@field files    lde.TestFileResult[]
---@field total    number
---@field failures number
---@field skipped  number
---@field error    string?
---@field external boolean? # true when tests ran under an external runner (busted)
---@field coverageRan boolean? # external runner was asked to collect coverage (busted --coverage)
---@field exitCode number? # exit code of the external runner
---@field coverage lde.Coverage? # line coverage collected during the run (--coverage)

--- Silences flush-left install/build progress so it doesn't interleave with indented test results; flags always restored, skipped in verbose mode.
---@param fn fun()
local function quiet(fn)
	if verbosity.isVerbose then return fn() end
	local wasQuiet, wasAnsiQuiet = verbosity.isQuiet, ansi.isQuiet
	verbosity.isQuiet, ansi.isQuiet = true, true
	local ok, result = pcall(fn)
	ansi.isQuiet, verbosity.isQuiet = wasAnsiQuiet, wasQuiet
	if not ok then error(result, 0) end
	return result
end

---@param pkg lde.Package
local function getLuaPathsForPackage(pkg)
	local modulesDir = pkg:getModulesDir()
	local luaPath =
		path.join(modulesDir, "?.lua") .. ";"
		.. path.join(modulesDir, "?", "init.lua") .. ";"
	const luaCPath =
		ffi.os == "Linux" ? path.join(modulesDir, "?.so") .. ";" :
		ffi.os == "Windows" ? path.join(modulesDir, "?.dll") .. ";" :
		path.join(modulesDir, "?.so") .. ";" .. path.join(modulesDir, "?.dylib") .. ";"
	return luaPath, luaCPath
end

---@param testFile   string
---@param luaPath    string
---@param luaCPath   string
---@param reporter   lde.TestReporter?
---@param coverage   lde.Coverage? # shared line-coverage collector, nil disables
---@return lde.TestFileResult
local function runTestFile(testFile, luaPath, luaCPath, reporter, coverage)
	local source, readErr = fs.read(testFile)
	if not source then
		return { file = testFile, results = {}, error = "Could not read: " .. (readErr or "?") }
	end

	local results = {}

	local state = lua.new()
	const g     = state:globals() --[[@as { package: { path: string?, cpath: string? } }]]
	const pkg   = g.package
	pkg.path    = luaPath
	pkg.cpath   = luaCPath

	-- Hook fires on all guest code; the collector filters to the package's files. Installing it disables the guest JIT, as expected.
	if coverage then
		state:setHook(function(event, info) coverage:hook(event, info) end, "line")
	end

	-- The host times each test: a shard's results are rendered by a parent (possibly
	-- another process), which has no clock reading for work it did not run.
	const startedAt = {} ---@type table<string, number>
	const timed = {
		onFileStart = reporter and reporter.onFileStart or nil,
		onFileDone  = reporter and reporter.onFileDone or nil,
		onSkip      = reporter and reporter.onSkip or nil,
		onStart     = function(name)
			startedAt[name] = ansi.now()
			if reporter and reporter.onStart then return reporter.onStart(name) end
		end,
		onPass = function(name, handle)
			if reporter and reporter.onPass then reporter.onPass(name, handle) end
		end,
		onFail = function(name, err, handle, file)
			if reporter and reporter.onFail then reporter.onFail(name, err, handle, file) end
		end,
	}

	const runSuite = ldetest.setup(state, timed, {
		file = testFile,
		onResult = function(name, ok, skipped, err)
			-- Spelled as the `lde.test.Result` member holds it: the alias tells the three apart by `ok`/`skipped`.
			local started = startedAt[name]
			const ms = started and math.floor((ansi.now() - started) * 1000) or nil
			if skipped then
				results[#results + 1] = { name = name, ok = true,      skipped = true, ms = ms }
			elseif ok == true then
				results[#results + 1] = { name = name, ok = true,       error = err,    ms = ms }
			else
				results[#results + 1] = { name = name, ok = false,      error = err,    ms = ms }
			end
		end,
	})

	-- Chunk name is the real path so debug.getinfo(1,"S").source in the guest is correct: packages like git2-sys locate native libs relative to their source file.
	local ok, err = pcall(state.eval, state, source, "@" .. testFile)
	if ok then
		-- Silences install/build progress for test bodies that install deps themselves (e.g. luarocks integration tests); guest module copies, so host reporter/verbose output is untouched.
		if not verbosity.isVerbose then
			pcall(state.eval, state,
				"local verbosity = package.loaded[\"lde-core.verbosity\"]\n"
				.. "if verbosity then verbosity.isQuiet = true end\n"
				.. "local ansi = package.loaded[\"ansi\"]\n"
				.. "if ansi then ansi.isQuiet = true end\n",
				"@lde-test.quiet")
		end
		ok, err = pcall(runSuite)
	end

	state:close()

	if not ok then
		return { file = testFile, results = {}, error = err }
	end
	-- A file registering no tests means the suite silently does nothing; treat it as a failure.
	if #results == 0 then
		return { file = testFile, results = {}, error = "No tests were registered" }
	end
	return { file = testFile, results = results }
end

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

	local jitTree = require("sea").getLuajitPath()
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
		for key, value in pairs(package.rockspecData?.variables or {}) do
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
			cmdLine = cmdLine .. " " .. Package.quoteShellArg(flag, isCmd)
		end
		-- cmd.exe re-parses the line with its own quote rules: the helper wraps
		-- it so /c cannot strip the quotes around the executable path.
		const shellBin, shellArgs, isCmdShell = toolchain.getShellExec(cmdLine)
		const opts = { cwd = package.dir, env = childEnv, stdout = "inherit", stderr = "inherit" }
		if isCmdShell then opts.unsafe = true end
		exitCode = process.exec(shellBin, shellArgs, opts)
		if exitCode ~= 0 then
			-- A failed spawn reports 1 with no output at all, so the exit code alone
			-- cannot say what went wrong; name the command that produced it.
			print("command backend exited " .. tostring(exitCode) .. ": " .. cmdLine)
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
	const spec = package.rockspecData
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
	quiet(function()
		package:installDependencies(testDeps, package.dir)
	end)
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
				if summaryAt then
					print()
					print("Coverage report: " .. reportPath)
					print(report:sub(summaryAt + 1))
				end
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
		exitCode = exitCode,
	}
end

--- Records size/mtime/hash of every file under tests/ so the copy refreshes only on real change, mirroring build.lua's build-input stamping.
const TEST_STAMP_FILE = ".lde-tests-stamp"
local TEST_STAMP_VERSION = 1

---@param testDir string
---@param stored table<string, lde.StampFile>
---@return boolean hasChanged
---@return table<string, lde.StampFile> current
local function checkTestsInputs(testDir, stored)
	const entries = {}
	for rel in fs.scan(testDir, "**") do
		entries[rel:gsub("\\", "/")] = path.join(testDir, rel)
	end
	return stamp.check(entries, stored)
end

--- Runs every test file in its own `lde test --shard-file` process so a suite's
--- slow files (network installs, native compiles, watcher timeouts) overlap.
--- Each shard records its file's results; this process renders that file the moment
--- the shard exits, so a file lands whole, in completion order, and never interleaves
--- with another. Rendering happens here rather than in the shard because a shard's
--- stdout is a pipe (no colors, and no clock reading for work it did not run). A live
--- line above the blocks reports files and tests as they finish.
---@param testFiles string[]
---@param package lde.Package
---@param jobs integer
---@param reporter lde.TestReporter?
---@param status boolean? # draw the live line (off when a parent captures this output)
---@return lde.TestResults
local function runSharded(testFiles, package, jobs, reporter, status)
	---@type table<string, { results: lde.test.Result[]?, error: string? }>
	const shards = {}

	const progress = status and #testFiles > 1
		and ansi.progress("Running " .. #testFiles .. " test files", { stream = "stdout" })
		or nil
	local finishedFiles, finishedTests, finishedFailures = 0, 0, 0

	--- Renders one file's records through the caller's reporter: the same shape a
	--- sequential run prints, with the durations the shard recorded.
	---@param file string
	---@param shard { results: lde.test.Result[]?, error: string? }
	local function renderFile(file, shard)
		if reporter == nil then return end
		if reporter.onFileStart then reporter.onFileStart(file) end
		for _, record in ipairs(shard.results or {}) do
			if record.skipped then
				if reporter.onSkip then reporter.onSkip(record.name) end
			elseif record.ok then
				if reporter.onPass then
					const handle = reporter.onStart and reporter.onStart(record.name) or nil
					reporter.onPass(record.name, handle, record.ms and record.ms / 1000 or nil)
				end
			elseif reporter.onFail then
				const handle = reporter.onStart and reporter.onStart(record.name) or nil
				reporter.onFail(record.name, record.error, handle, file)
			end
		end
		if reporter.onFileDone then reporter.onFileDone(file) end
	end

	---@param file string
	---@param shard { results: lde.test.Result[]?, error: string? }
	---@param output string # anything the file itself printed
	local function flushBlock(file, shard, output)
		if progress then progress:clear() end
		if output ~= "" and reporter ~= nil then
			io.write(output)
			io.flush()
		end
		renderFile(file, shard)
		if progress then
			progress:update(finishedFiles / #testFiles,
				string.format("%d tests, %d failed", finishedTests, finishedFailures))
		end
	end

	childPool.run({
		items = testFiles,
		jobs = jobs,
		pollMs = 2,
		prefix = "lde-shards",
		---@param relPath string
		---@param resultFile string
		argvFor = function(relPath, resultFile)
			local args = { "test", "--shard-file", relPath, "--shard-results", resultFile }
			-- A --tree run must keep every shard on the same tree.
			if dirs.getDir() ~= dirs.getUserDir() then
				args[#args + 1] = "--tree"
				args[#args + 1] = dirs.getDir()
			end
			return args
		end,
		---@param relPath string
		---@param err string?
		spawnErrorResult = function(relPath, err)
			return {
				files = {},
				error = "failed to start test shard for " .. relPath .. ": " .. (err or "spawn failed"),
			}
		end,
		---@param relPath string
		---@param decoded table?
		---@param output string
		---@param exitCode number?
		onDone = function(relPath, decoded, output, exitCode)
			if decoded then
				const first = decoded.files and decoded.files[1]
				shards[relPath] = {
					results = first and first.results,
					error = (first and first.error) or decoded.error,
				}
			else
				-- The exit code is the only clue when a shard dies without writing
				-- results or printing anything (a crash, or an os.exit).
				shards[relPath] = {
					error = "test shard failed" .. (exitCode and (" (exit " .. tostring(exitCode) .. ")") or "")
						.. (output ~= "" and (": " .. output) or ""),
				}
				-- A shard that died printed nothing useful; surface its output instead.
				output = output ~= "" and ("  " .. relPath .. "\n" .. output .. "\n") or ""
			end
			finishedFiles += 1
			for _, r in ipairs(shards[relPath].results or {}) do
				finishedTests += 1
				if not r.ok then finishedFailures += 1 end
			end
			flushBlock(relPath, shards[relPath], output)
		end,
	})

	if progress then progress:clear() end

	local files         = {}
	local totalTests    = 0
	local totalFailures = 0
	local totalSkipped  = 0

	for _, relativePath in ipairs(testFiles) do
		-- The shard already printed this file's header and records; only the
		-- counts and file-level errors are needed here.
		const shard = shards[relativePath] or {}
		---@type lde.TestFileResult
		const fileResult = { file = relativePath, results = shard.results or {}, error = shard.error }

		local failCount = 0
		local skipCount = 0
		for _, r in ipairs(fileResult.results) do
			if r.skipped then skipCount += 1
			elseif not r.ok then failCount += 1
			end
		end
		if fileResult.error then failCount += 1 end

		totalTests    = totalTests    + #fileResult.results - skipCount + (fileResult.error and 1 or 0)
		totalFailures += failCount
		totalSkipped  += skipCount
		files[#files + 1] = fileResult
	end

	return {
		package  = package,
		files    = files,
		total    = totalTests,
		failures = totalFailures,
		skipped  = totalSkipped,
	}
end

---@param package  lde.Package
---@param reporter lde.TestReporter?
---@param filters  string[]?
---@param opts     { coverage: boolean?, jobs: integer?, isShard: boolean?, status: boolean? }?
---@return lde.TestResults
local function runTests(package, reporter, filters, opts)
	opts = opts or {}
	-- A shard child runs one file of an already-installed package: installing
	-- again (and rewriting the lockfile concurrently, once per shard) is redundant.
	if not opts.isShard then
		-- Silence install/build progress so its flush-left bars/downloads don't interleave with indented test results.
		quiet(function()
			package:installDependencies()
			package:installDevDependencies()
			package:build()
		end)
	end

	if package.isRockspec then
		return runRockspecTests(package, filters, opts.coverage)
	end

	local coverage
	if opts.coverage then
		coverage = coverageModule.new({
			package:getTargetDir() .. path.separator,
			package:getSrcDir() .. path.separator,
		}, package:getDir())
	end

	local testDir = package:getTestDir()
	if not fs.exists(testDir) then
		return {
			package  = package,
			files    = {},
			total    = 0,
			failures = 0,
			skipped  = 0,
			error    = "No tests directory found in package: " .. testDir
		}
	end

	local luaPath, luaCPath = getLuaPathsForPackage(package)

	-- Expose tests/ at target/tests: symlink for pure-Lua, copy for build-script packages (a symlink could be wiped by build output), stamped so edits are never served stale but unchanged runs don't re-copy.
	local targetTestsDir = path.join(package:getModulesDir(), "tests")
	local testsDir = testDir -- where the runner scans and executes from
	if teal:hasSource(testDir) then
		if fs.islink(targetTestsDir) then
			fs.delete(targetTestsDir)
		elseif fs.exists(targetTestsDir) then
			fs.rmdir(targetTestsDir)
		end
		teal:compileDir(testDir, targetTestsDir)
		testsDir = targetTestsDir
	elseif package:hasBuildScript() then
		local stampPath = path.join(targetTestsDir, TEST_STAMP_FILE)
		const stored = stamp.read(stampPath, TEST_STAMP_VERSION)
		local hasChanged, current = checkTestsInputs(testDir, stored)
		if hasChanged or not fs.exists(targetTestsDir) then
			if fs.islink(targetTestsDir) then
				fs.delete(targetTestsDir)
			elseif fs.exists(targetTestsDir) then
				fs.rmdir(targetTestsDir)
			end
			fs.copy(testDir, targetTestsDir)
			fs.write(stampPath, json.encode({ version = TEST_STAMP_VERSION, files = current }))
		end
	elseif not fs.exists(targetTestsDir) then
		fs.mklink(testDir, targetTestsDir)
	elseif not fs.islink(targetTestsDir) then
		-- A real dir left from a source-language run: replace with a symlink so pure-Lua tests run from source.
		fs.rmdir(targetTestsDir)
		fs.mklink(testDir, targetTestsDir)
	end

	local testFiles = {}
	for testFile in fs.scan(testsDir, "**" .. path.separator .. "*.test.lua") do
		testFiles[#testFiles + 1] = testFile
	end

	if filters and #filters > 0 then
		-- Fresh list: monorepo `lde test` shares one filters table across packages, each resolving it against its own tests/ dir.
		const globs = {}
		-- Map any .tl filter onto the compiled .lua name: test files execute as compiled Lua.
		for _, filter in ipairs(filters) do
			globs[#globs + 1] = (filter:gsub("%.tl$", ".lua"))
		end

		for i, filter in ipairs(globs) do
			const first = filter:sub(1, 1)
			-- Project-relative when explicitly rooted ("./", "/", "C:\") or pointing at a real file; else it stays a glob under tests/.
			const resolved = path.resolve(env.cwd(), filter)
			if first == "." or first == "/" or (ffi.os == "Windows" and filter:match("^%a:\\")) or fs.exists(resolved) then
				const rel = path.relative(testDir, resolved)
				if rel and not rel:match("^%.%.") then
					globs[i] = rel == "." and "*" or rel
				end
			end
		end
		const filtered = {}
		for _, relPath in ipairs(testFiles) do
			for _, glob in ipairs(globs) do
				if string.find(relPath, fs.globToPattern(glob)) then
					filtered[#filtered + 1] = relPath
					break
				end
			end
		end
		testFiles = filtered
	end

	if opts.jobs and opts.jobs > 1 and #testFiles > 1 and not coverage and not verbosity.isVerbose then
		return runSharded(testFiles, package, opts.jobs, reporter, opts.status)
	end

	local files         = {}
	local totalTests    = 0
	local totalFailures = 0
	local totalSkipped  = 0

	for _, relativePath in ipairs(testFiles) do
		local testFile = path.join(testsDir, relativePath)

		if reporter and reporter.onFileStart then reporter.onFileStart(relativePath) end

		const fileResult = runTestFile(testFile, luaPath, luaCPath, reporter, coverage)
		fileResult.file  = relativePath

		local failCount = 0
		local skipCount = 0
		for _, r in ipairs(fileResult.results) do
			if r.skipped then skipCount += 1
			elseif not r.ok then failCount += 1
			end
		end

		const fileFailed = fileResult.error ? true : false
		if fileFailed then failCount += 1 end

		totalTests    = totalTests    + #fileResult.results - skipCount + (fileFailed and 1 or 0)
		totalFailures += failCount
		totalSkipped += skipCount

		files[#files + 1] = fileResult

		if reporter and reporter.onFileDone then reporter.onFileDone(relativePath) end
	end

	return {
		package  = package,
		files    = files,
		total    = totalTests,
		failures = totalFailures,
		skipped  = totalSkipped,
		coverage = coverage,
	}
end

return runTests

--- The program `lde`. `--version` and running something have to start quickly, so everything here is loaded when
--- it is needed.

-- What is loaded now stays, so looking for garbage would find none. After a collection the next one comes at a multiple of
-- what there is, which are 40 KB now: with this it comes at 1.6 MB, and most commands are over before that.
collectgarbage("setpause", 4000)
collectgarbage()
collectgarbage("setpause", 200)

--- All of lde is in the program, or in the places its launcher has set. A file in the directory it is started in must
--- never become a part of it: that may be a repository which nobody has looked at yet.
---@param searchPath string
---@return string
local function withoutCurrentDirectory(searchPath)
	const places = {} ---@type string[]
	for place in searchPath:gmatch("[^;]+") do
		if place:sub(1, 1) ~= "." then places[#places + 1] = place end
	end
	return table.concat(places, ";")
end
package.path, package.cpath = withoutCurrentDirectory(package.path), withoutCurrentDirectory(package.cpath)

const clap = require("clap")
const options = require("lde.cli.options")

-- Most commands are over within 50 ms, and a third of that went into compiling loops which then ended. Only those
-- which really go on are worth it. A program that lde runs has a state, and settings, of its own.
jit.opt.start("hotloop=500", "hotexit=100")

--- Without this, Windows shows ✓ as something else.
local function useUtf8()
	const isFound, winapi = pcall(require, "winapi")
	---@cast winapi { kernel32: { setConsoleOutputCP: fun(page: integer), ConsoleCP: { UTF8: integer } } }
	if isFound then winapi.kernel32.setConsoleOutputCP(winapi.kernel32.ConsoleCP.UTF8) end
end

---@param words string[]
local function start(words)
	if require("lde-core.run.lua-program").isRunning() then return require("lde.cli.evaluate").interpreter(words) end
	const own, foreign = options.split(words)
	local args = clap.parse(own)
	-- The words after it may be anything, as they are not complete.
	if args:peek() == "__complete" then
		args:pop()
		return require("lde.cli.complete")(args:drain())
	end

	const chosen = options.take(args)
	options.apply(chosen)
	if #foreign > 0 then
		const all = args:drain()
		-- Nothing behind this is taken for an option.
		if foreign[1] ~= "--" then all[#all + 1] = "--" end
		for _, word in ipairs(foreign) do all[#all + 1] = word end
		args = clap.parse(all)
	end
	if chosen.wantsVersion then return print(require("lde-core.base.version")) end

	const isCode = chosen.luaArgs ~= nil or chosen.code ~= nil
	if not isCode and (chosen.wantsHelp or args:count() == 0 and not chosen.wantsSetup and not chosen.wantsMingw) then
		return require("lde.cli.list").get("help").run(args)
	end

	options.requireDirectory()
	if chosen.luaArgs then return require("lde.cli.evaluate").interpreter(chosen.luaArgs) end
	if chosen.code then return require("lde.cli.evaluate").code(chosen.code) end
	if chosen.wantsSetup then return require("lde.cli.setup")() end
	if chosen.wantsMingw and jit.os ~= "Windows" then
		return require("lde-core.base.console").warning("--ensure-mingw is only for Windows: here, the compiler of the system is used")
	end
	if chosen.wantsMingw then return require("lde-core.native.mingw").ensureMingw(0) end
	require("lde.cli.dispatch")(assert(args:pop()), args)
end

if jit.os == "Windows" then useUtf8() end
require("lde-core.base.consent").getAsker = || -> require("lde.util.prompt").isInteractive and require("lde.util.ask-build") or nil
const words = { ... } ---@type string[]
-- What follows belongs to a program which is not trusted. Nothing of it may be taken for an option of lde.
local function run()
	if words[1] ~= "__sandbox" then return start(words) end
	table.remove(words, 1)
	require("lde-core.sandbox").main(words)
end
const isDone, failure = xpcall(run, err -> { value = err, trace = debug.traceback(tostring(err), 2) })
if not isDone then
	---@cast failure { value: unknown, trace: string }
	require("lde-core.base.error").show(failure.value, failure.trace)
end

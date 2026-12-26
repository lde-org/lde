const ansi = require("ansi")
const tui = require("tui")

const console = require("lde-core.base.console")
const highlight = require("lde-core.base.highlight")
const packages = require("lde-core.package")
const project = require("lde.util.project")
const prompt = require("lde.util.prompt")
const runPackage = require("lde-core.run.package")
const runtime = require("lde-core.run.runtime")
const values = require("lde.commands.repl.values")

--- Each line is a chunk of its own, so what it declares has to become global to be there in the next one.
---@param line string
---@return string
local function makeGlobal(line)
	return (line:gsub("^%s*local%s+function%s+([%a_][%w_]*)%s*%(", "function %1(")
		:gsub("^%s*local%s+([%a_][%w_%s,]-)%s*=", "%1 =")
		:gsub("^%s*const%s+([%a_][%w_%s,]-)%s*=", "%1 ="))
end

---@return lua.State state
---@return lua.Table globals
---@return fun() cleanup
local function createState()
	---@param code integer?
	local function exit(code) os.exit(code or 0) end
	const options = { args = { [0] = "repl" }, globals = { exit = exit } } ---@type lde.ExecuteOptions
	const package = packages.open()
	if not package then return runtime.createState(options) end
	project.prepare(package)
	if prompt.isInteractive then console.info("Package " .. package:getName(), console.path(package:getDir())) end
	return runPackage.createState(package, options)
end

---@param globals lua.Table
---@return fun(isContinued: boolean): string?, string? # A line, or nothing and why.
local function makeReader(globals)
	-- A prompt would only be noise in `lde repl < script.lua`.
	if not prompt.isInteractive then return || -> io.read() end
	const history = {} ---@type string[]
	return isContinued -> tui.edit({
		terminal = prompt.terminal,
		prompt = ansi.colorize("cyan", isContinued and "… " or "> "),
		history = history,
		highlight = highlight,
		complete = before -> values.complete(globals, before),
	})
end

local function run()
	if prompt.isInteractive then
		print(ansi.colorize("bold", "lde " .. require("lde-core.base.version")) .. ansi.colorize("gray", "  exit() or Ctrl+D to leave"))
	end
	const state, globals, cleanup = createState()
	const read = makeReader(globals)
	local code = "" -- Of a statement which is not complete yet.
	while true do
		local line, reason = read(code ~= "")
		if reason == "cancelled" and code ~= "" then code, line = "", "" end
		if not line or line == "exit()" or line == "quit()" then break end

		code = (code ~= "" and code .. "\n" or "") .. makeGlobal(line)
		const isDone, result = state:load(code, "repl"):pcall()
		if not isDone and tostring(result):find("<eof>", 1, true) then continue end
		code = ""
		if not isDone then
			console.error(tostring(result))
		elseif result ~= nil then
			print(values.format(result))
		end
	end
	state:close()
	cleanup()
end

---@type lde.Command
return {
	name = "repl",
	usage = "lde repl",
	summary = "Try out Lua interactively",
	description = "Start an interactive LuaJIT REPL in the project context.",
	run = run,
}

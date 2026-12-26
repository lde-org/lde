const ansi = require("ansi")
const clap = require("clap")
const tui = require("tui")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const finder = require("lde.commands.search.find")
const packages = require("lde-core.package")
const prompt = require("lde.util.prompt")

const DEFAULT_LIMIT = 10
const VERSION_WIDTH, MAX_NAME_WIDTH = 9, 32
const USAGE = "lde search <query> [--all]"

---@param result lde.search.Result
---@param nameWidth integer
---@return string
local function formatRow(result, nameWidth)
	return table.concat({
		ansi.pad(result.name, nameWidth),
		ansi.colorize("green", ansi.pad(finder.getLatest(result), VERSION_WIDTH)),
		-- LuaRocks has no list of descriptions.
		ansi.colorize("gray", result.isRock and "luarocks" or result.description or ""),
	}, "  ")
end

---@param results lde.search.Result[]
---@param count integer
---@return integer
local function widestName(results, count)
	local width = 0
	for index = 1, count do width = math.max(width, ansi.width(assert(results[index]).name)) end
	return math.min(width, MAX_NAME_WIDTH)
end

--- Lets the user choose one, and adds or installs it.
---@param results lde.search.Result[]
---@param height integer
local function choose(results, height)
	const command = packages.open() and "add" or "install"
	const nameWidth = widestName(results, #results)
	const index = tui.list({
		terminal = prompt.terminal,
		height = height,
		count = || -> #results,
		line = at -> formatRow(assert(results[at]), nameWidth),
		footer = "enter to " .. command .. ", esc to leave",
	})
	const chosen = index and results[index]
	if not chosen then return end
	const name = (chosen.isRock and "rocks:" or "") .. chosen.name
	const chosenCommand = require("lde.commands." .. command) --[[@as lde.Command]]
	chosenCommand.run(clap.parse({ name }))
end

---@param args clap.Args
local function run(args)
	const hasAll = args:flag("all")
	args:flag("rocks") -- They are always included. Older versions of lde had to be asked.
	const rocksQuery = args:peek()?.:match("^rocks:(.*)")
	const query = (rocksQuery or args:peek() or ""):lower()
	if query == "" then errors.raise("Usage: " .. USAGE) end

	const results = finder.find(query, rocksQuery ~= nil)
	if #results == 0 then return console.info("No package matches '" .. query .. "'") end
	const limit = hasAll and #results or math.min(#results, DEFAULT_LIMIT)
	if prompt.isInteractive then return choose(results, limit) end

	const nameWidth = widestName(results, limit)
	for index = 1, limit do print((formatRow(assert(results[index]), nameWidth):gsub("%s+$", ""))) end
	if #results > limit then print(ansi.colorize("gray", #results - limit .. " more, shown with --all")) end
end

---@type lde.Command
return {
	name = "search",
	usage = USAGE,
	summary = "Find packages",
	description = "Search names, descriptions and tags in the lde registry, and names on LuaRocks.",
	arguments = "<query>  Part of a name, description or tag; rocks:<query> searches LuaRocks only",
	options = { { name = "--all", text = "Show every match instead of the first 10" } },
	run = run,
}

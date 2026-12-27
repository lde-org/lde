const ansi = require("ansi")

const list = require("lde.cli.list")
const options = require("lde.cli.options")

--- What a description needs at least, or it goes below what it describes.
const MIN_TEXT_WIDTH = 30

--- Longer lines are hard to read, also if there is room.
const MAX_WIDTH = 100

---@class lde.help.Row
---@field left string
---@field text string

---@return integer
local function getWidth() return math.min(require("tui").Terminal.new("stdout"):columns(), MAX_WIDTH) end

--- Breaks between words. The lines after the first start below it.
---@param text string
---@param indent integer
---@param width integer
---@return string
local function wrap(text, indent, width)
	const lines = {} ---@type string[]
	local line = ""
	for word in text:gmatch("%S+") do
		if line ~= "" and indent + ansi.width(line) + 1 + ansi.width(word) > width then
			lines[#lines + 1], line = line, word
		else
			line ..= (line ~= "" and " " or "") .. word
		end
	end
	lines[#lines + 1] = line
	return table.concat(lines, "\n" .. (" "):rep(indent))
end

---@param title string
---@param rows lde.help.Row[]
local function printRows(title, rows)
	print("\n" .. ansi.colorize("bold", title))
	const width = getWidth()
	local column = 0
	for _, row in ipairs(rows) do column = math.max(column, ansi.width(row.left)) end
	const indent = column + 4
	const isNarrow = width - indent < MIN_TEXT_WIDTH
	for _, row in ipairs(rows) do
		if isNarrow then
			print("  " .. ansi.colorize("bold", row.left) .. "\n    " .. wrap(row.text, 4, width))
		else
			print("  " .. ansi.colorize("bold", ansi.pad(row.left, column)) .. "  " .. wrap(row.text, indent, width))
		end
	end
end

---@param shown lde.CommandOption[]
---@return lde.help.Row[]
local function toRows(shown)
	const rows = {} ---@type lde.help.Row[]
	for index, option in ipairs(shown) do
		const names = option.short and option.short .. ", " .. option.name or option.name
		rows[index] = { left = names .. (option.value and " <" .. option.value .. ">" or ""), text = option.text }
	end
	return rows
end

---@param command lde.Command
local function printCommand(command)
	const width = getWidth()
	print(wrap(command.description, 0, width))
	print("\n" .. ansi.colorize("bold", "Usage"))
	print("  " .. wrap(command.usage, 4, width))
	for _, alias in ipairs(command.aliases or {}) do
		print("  " .. ansi.colorize("gray", "lde " .. alias .. " is the same"))
	end
	if command.arguments then
		const name, text = command.arguments:match("^(%S+)%s+(.*)$")
		printRows("Arguments", { { left = name or "", text = text or "" } })
	end
	if command.options then printRows("Options", toRows(command.options)) end
	print("\n" .. ansi.colorize("gray", "Options for every command: lde help options"))
end

local function printGlobalOptions()
	print("Options which belong to no command.")
	printRows("With every command", toRows(options.everywhere))
	printRows("Without a command", toRows(options.withoutCommand))
end

local function printOverview()
	print(ansi.colorize("bold", "lde") .. " " .. ansi.colorize("gray", require("lde-core.base.version"))
		.. "  The package manager and toolkit for Lua")
	print("\n" .. ansi.colorize("bold", "Usage"))
	print("  lde <command> " .. ansi.colorize("gray", "[options]"))
	print("  lde <command> --help  " .. ansi.colorize("gray", "More about a command"))
	for _, group in ipairs(list.groups) do
		print("\n" .. ansi.colorize("bold", group.title))
		for _, command in ipairs(group.commands) do
			print("  " .. ansi.colorize("bold", ansi.pad(command.name, 10)) .. "  " .. command.summary)
		end
	end
	print("\n" .. ansi.colorize("brightBlue", "https://lde.sh") .. "  " .. ansi.colorize("brightBlue", "https://lde.sh/discord"))
end

---@param args clap.Args
local function run(args)
	const name = args:pop()
	if not name then return printOverview() end
	if name == "options" then return printGlobalOptions() end
	printCommand(list.get(name))
end

---@return string[]
local function complete()
	const names = list.names(true)
	names[#names + 1] = "options"
	return names
end

---@type lde.Command
return {
	name = "help",
	usage = "lde help [<command> | options]",
	description = "Show help for a command, or the full command list.",
	arguments = "<command>  Show detailed help for this command, or for the options which every command has",
	complete = complete,
	run = run,
}

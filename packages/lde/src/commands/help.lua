const ansi = require("ansi")

const list = require("lde.cli.list")
const options = require("lde.cli.options")

const NAME_WIDTH = 10

---@param title string
local function heading(title)
	print("\n" .. ansi.colorize("bold", title))
end

---@param title string
---@param shown lde.CommandOption[]
local function printOptions(title, shown)
	heading(title)
	const rows = {} ---@type { left: string, text: string }[]
	local width = 0
	for index, option in ipairs(shown) do
		const left = option.name .. (option.value and " <" .. option.value .. ">" or "")
		rows[index] = { left = left, text = option.text }
		width = math.max(width, #left)
	end
	table.sort(rows, |a, b| -> a.left < b.left)
	for _, row in ipairs(rows) do print("  " .. ansi.colorize("cyan", ansi.pad(row.left, width)) .. "  " .. row.text) end
end

---@param command lde.Command
local function printCommand(command)
	print(command.description)
	heading("Usage")
	print("  " .. command.usage)
	for _, alias in ipairs(command.aliases or {}) do
		print(ansi.colorize("gray", "  '" .. alias .. "' is short for '" .. command.name .. "'"))
	end
	if command.arguments then
		heading("Arguments")
		print("  " .. command.arguments)
	end
	if command.options then printOptions("Options", command.options) end
	printOptions("Options of every command", options.everywhere)
	printOptions("Options without a command", options.withoutCommand)
end

local function printOverview()
	print(ansi.colorize("bold", "lde") .. " " .. require("lde-core.base.version") .. "  "
		.. ansi.colorize("gray", "package manager and toolkit for Lua"))
	heading("Usage")
	print("  lde <command> [options]")
	print("  lde <command> --help")
	for _, group in ipairs(list.groups) do
		heading(group.title)
		for _, name in ipairs(group.commands) do
			print("  " .. ansi.colorize("cyan", ansi.pad(name, NAME_WIDTH)) .. "  " .. list.get(name).summary)
		end
	end
	print("\n" .. ansi.colorize("gray", "https://lde.sh  https://lde.sh/discord"))
end

---@param args clap.Args
local function run(args)
	const name = args:pop()
	if name then printCommand(list.get(name)) else printOverview() end
end

---@type lde.Command
return {
	name = "help",
	usage = "lde help [<command>]",
	summary = "Show how to use a command",
	description = "Show help for a command, or the full command list.",
	arguments = "<command>  Show detailed help for this command",
	complete = || -> list.names(true),
	run = run,
}

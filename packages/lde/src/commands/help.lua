const ansi = require("ansi")
const util = require("util")

const usage = require("lde.commands.usage")
const suggest = require("lde.util.suggest")

const currentVersion = require("lde-core.base.version")

const COMMAND_WIDTH = 10

---@param title string
local function heading(title)
	print("\n" .. ansi.colorize("bold", title))
end

---@param opts table<string, { arg?: string, desc: string }>
local function printOptions(opts)
	local rows = {}
	for flag, info in pairs(opts) do
		local left = flag .. (info.arg and (" <" .. info.arg .. ">") or "")
		rows[#rows + 1] = { left = left, desc = info.desc }
	end
	table.sort(rows, |a, b| -> a.left < b.left)

	local width = 0
	for _, row in ipairs(rows) do
		width = math.max(width, #row.left)
	end

	for _, row in ipairs(rows) do
		print("  " .. ansi.colorize("cyan", ansi.pad(row.left, width)) .. "  " .. row.desc)
	end
end

---@param name string
local function forCommand(name)
	const canonical = usage.aliases[name] or name
	const spec = usage.commands[canonical]
	if not spec then
		local hint = suggest.command(name, usage.names) or "Run 'lde help' to see all commands."
		require("lde-core.base.error").raise("Unknown command '" .. name .. "'", { hint = hint })
	end

	print(spec.description)
	heading("Usage")
	print("  " .. spec.usage)
	if name ~= canonical then print(ansi.colorize("gray", "  '" .. name .. "' is short for '" .. canonical .. "'")) end

	if spec.arguments then
		heading("Arguments")
		print("  " .. spec.arguments)
	end
	if spec.options then
		heading("Options")
		printOptions(spec.options)
	end
	heading("Options of every command")
	printOptions(usage.globalFlags)
	heading("Options without a command")
	printOptions(usage.topLevelFlags)
end

--- The commands by what they are for. What they do is in `usage`, in more words.
---@type { title: string, commands: string[][] }[]
const GROUPS = {
	{ title = "Run", commands = {
		{ "run", "Run the project, a script or a file" },
		{ "test", "Run the tests" },
		{ "x", "Run a package without installing it" },
		{ "repl", "Try out Lua" },
	} },
	{ title = "Projects", commands = {
		{ "new", "Create a project" },
		{ "init", "Make this directory a project" },
	} },
	{ title = "Dependencies", commands = {
		{ "add", "Add a package: json, rocks:lpeg, gh:owner/repo" },
		{ "remove", "Remove a package" },
		{ "sync", "Install what lde.json asks for" },
		{ "update", "Move to newer versions" },
		{ "outdated", "Show what has a newer version" },
		{ "tree", "Show which package needs which" },
		{ "search", "Find packages, here and on luarocks" },
	} },
	{ title = "Build", commands = {
		{ "compile", "Make an executable, an app or a web page" },
		{ "bundle", "Make one Lua file" },
		{ "bloat", "Show what takes the space" },
	} },
	{ title = "Publish", commands = {
		{ "publish", "Publish this package" },
		{ "login", "Log in to GitHub" },
		{ "logout", "Log out of GitHub" },
	} },
	{ title = "Tools and lde itself", commands = {
		{ "install", "Install a program from a package" },
		{ "uninstall", "Remove a program" },
		{ "upgrade", "Upgrade lde" },
		{ "completion", "Print completions for bash, zsh or fish" },
		{ "help", "Show how to use a command" },
	} },
}

---@param args? clap.Args
local function main(args)
	if args and args:count() > 0 then
		const target = args:pop()
		if target then
			forCommand(target)
			return
		end
	end

	print(ansi.colorize("bold", "lde") .. " " .. currentVersion .. "  " .. ansi.colorize("gray", "package manager and toolkit for Lua"))
	heading("Usage")
	print("  lde <command> [options]")
	print("  lde <command> --help")
	for _, group in ipairs(GROUPS) do
		heading(group.title)
		for _, command in ipairs(group.commands) do
			print("  " .. ansi.colorize("cyan", ansi.pad(assert(command[1]), COMMAND_WIDTH)) .. "  " .. assert(command[2]))
		end
	end
	print("\n" .. ansi.colorize("gray", "https://lde.sh  https://lde.sh/discord"))
end

---@class lde.help
---@field main fun(args?: clap.Args)
---@field forCommand fun(name: string)
const help = { main = main, forCommand = forCommand }

return help

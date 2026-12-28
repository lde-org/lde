--- Which commands there are. What each one does and takes is said by its own file, which is only loaded when it
--- is needed: starting lde has to be quick.
const errors = require("lde-core.base.error")
const suggest = require("lde.util.suggest")

---@class lde.CommandOption
---@field name string # "--git", or "-e"
---@field short string? # Another name for it: "-C".
---@field value string? # What comes after it: "url".
---@field text string
---@field kind ("directory" | "file")? # What a shell offers as the value.
---@field choices string[]? # All values there are.

--- What every file in `commands/` returns. Help, completion and suggestions are made from this.
---@interface lde.Command
---@field name string
---@field aliases string[]? # Also to be listed in ALIASES below.
---@field usage string
---@field description string
---@field arguments string?
---@field options lde.CommandOption[]?
---@field complete (fun(current: string): string[])? # What the arguments may be. By default a shell offers files.
---@field run fun(args: clap.Args)

---@class lde.CommandGroup
---@field title string
---@field commands { name: string, summary: string }[]

const list = {}

--- In the order of the overview. What it says about each command is here, and not in the file of the command: `lde` alone
--- would have to load all of them for it.
---@type lde.CommandGroup[]
list.groups = {
	{ title = "Run", commands = {
		{ name = "run", summary = "Run the project, a script or a file" },
		{ name = "test", summary = "Run the tests" },
		{ name = "x", summary = "Run a package without installing it" },
		{ name = "repl", summary = "Try out Lua interactively" },
	} },
	{ title = "Projects", commands = {
		{ name = "new", summary = "Create a project" },
		{ name = "init", summary = "Make this directory a project" },
	} },
	{ title = "Dependencies", commands = {
		{ name = "add", summary = "Add a package: json, rocks:lpeg, gh:owner/repo" },
		{ name = "remove", summary = "Remove a package" },
		{ name = "sync", summary = "Install what lde.json asks for" },
		{ name = "update", summary = "Move to newer versions" },
		{ name = "outdated", summary = "Show what has a newer version" },
		{ name = "tree", summary = "Show which package needs which" },
		{ name = "search", summary = "Find packages" },
	} },
	{ title = "Build", commands = {
		{ name = "compile", summary = "Make an executable, an app or a web page" },
		{ name = "bundle", summary = "Make one Lua file" },
		{ name = "bloat", summary = "Show what takes the space" },
	} },
	{ title = "Publish", commands = {
		{ name = "publish", summary = "Publish this package to the registry" },
		{ name = "login", summary = "Log in to GitHub" },
		{ name = "logout", summary = "Log out of GitHub" },
	} },
	{ title = "Tools and lde itself", commands = {
		{ name = "install", summary = "Install a program from a package" },
		{ name = "uninstall", summary = "Remove a program" },
		{ name = "upgrade", summary = "Upgrade lde" },
		{ name = "completion", summary = "Print completions for bash, zsh or fish" },
		{ name = "help", summary = "Show how to use a command" },
	} },
}

const ALIASES = { i = "install" } ---@type table<string, string>

--- `init` cannot be the name of a module.
const FILES = { init = "initialize" } ---@type table<string, string>

--- What other tools have, and people look for.
const ELSEWHERE = { build = "`lde run`, `lde test` and `lde compile` build what they need, and `lde sync` does only that." } ---@type table<string, string>

const known = {} ---@type table<string, true>
for _, group in ipairs(list.groups) do
	for _, command in ipairs(group.commands) do known[command.name] = true end
end

--- The names of all commands, sorted.
---@param hasAliases boolean?
---@return string[]
function list.names(hasAliases)
	const names = {} ---@type string[]
	for name in pairs(known) do names[#names + 1] = name end
	if hasAliases then
		for alias in pairs(ALIASES) do names[#names + 1] = alias end
	end
	table.sort(names)
	return names
end

---@param name string # Of a command, or an alias.
---@return lde.Command?
function list.find(name)
	name = ALIASES[name] or name
	return known[name] and require("lde.commands." .. (FILES[name] or name)) --[[@as lde.Command]] or nil
end

--- Like `find`, but raises an error if there is no such command.
---@param name string
---@return lde.Command
function list.get(name)
	const command = list.find(name)
	if not command then
		errors.raise("Unknown command '" .. name .. "'", {
			hint = ELSEWHERE[name] or suggest(name, list.names()) or "Run `lde help` to see all commands.",
		})
	end ---@cast command -nil
	return command
end

return list

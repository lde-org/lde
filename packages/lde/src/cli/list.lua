--- Which commands there are. What each one does and takes is said by its own file, which is only loaded when it
--- is needed: starting lde has to be quick.
const errors = require("lde-core.base.error")
const suggest = require("lde.util.suggest")

---@class lde.CommandOption
---@field name string # "--git", or "-C"
---@field value string? # What comes after it: "url".
---@field text string
---@field kind ("directory" | "file")? # What a shell offers as the value.
---@field choices string[]? # All values there are.

--- What every file in `commands/` returns. Help, completion and suggestions are made from this.
---@interface lde.Command
---@field name string
---@field aliases string[]? # Also to be listed in ALIASES below.
---@field usage string
---@field summary string # For the overview, so a few words.
---@field description string
---@field arguments string?
---@field options lde.CommandOption[]?
---@field complete (fun(current: string): string[])? # What the arguments may be. By default a shell offers files.
---@field run fun(args: clap.Args)

const list = {}

--- In the order of the overview.
list.groups = {
	{ title = "Run", commands = { "run", "test", "x", "repl" } },
	{ title = "Projects", commands = { "new", "init" } },
	{ title = "Dependencies", commands = { "add", "remove", "sync", "update", "outdated", "tree", "search" } },
	{ title = "Build", commands = { "compile", "bundle", "bloat" } },
	{ title = "Publish", commands = { "publish", "login", "logout" } },
	{ title = "Tools and lde itself", commands = { "install", "uninstall", "upgrade", "completion", "help" } },
} ---@type { title: string, commands: string[] }[]

const ALIASES = { i = "install" } ---@type table<string, string>

--- `init` cannot be the name of a module.
const FILES = { init = "initialize" } ---@type table<string, string>

const known = {} ---@type table<string, true>
for _, group in ipairs(list.groups) do
	for _, name in ipairs(group.commands) do known[name] = true end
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
			hint = suggest(name, list.names()) or "Run `lde help` to see all commands.",
		})
	end ---@cast command -nil
	return command
end

return list

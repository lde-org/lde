--- What `lde new` and `lde init` have in common. In a pipe nobody can answer, so there the defaults are used.
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const prompt = require("lde.util.prompt")
const scaffold = require("lde-core.scaffold")

const project = {}

const TYPES = {
	{ value = "blank", detail = "prints hello world" },
	{ value = "library", detail = "other projects can require() it" },
} ---@type tui.Choice[]
const LANGUAGES = {
	{ value = "lua" },
	{ value = "teal", detail = "Lua with types" },
} ---@type tui.Choice[]

project.options = {
	{
		name = "--type", value = "blank|library", choices = { "blank", "library" },
		text = "Scaffold a blank runnable app or a library module (default: blank)",
	},
	{
		name = "--language", value = "lua|teal", choices = { "lua", "teal" },
		text = "Entry point language; teal adds a check script and tlconfig.lua (default: lua)",
	},
	{ name = "--name", value = "pkg", text = "Manifest name (default: the directory name)" },
} ---@type lde.CommandOption[]

---@param args clap.Args
---@param flag string
---@param choices tui.Choice[]
---@return string?
local function takeChoice(args, flag, choices)
	const value = args:option(flag)
	const names = {} ---@type string[]
	for index, choice in ipairs(choices) do
		if value == choice.value then return value end
		names[index] = "'" .. choice.value .. "'"
	end
	if value then errors.raise(("Invalid --%s '%s' (expected %s)"):format(flag, value, table.concat(names, " or "))) end
	return nil
end

--- What the options say about the new package. To be read before the arguments without an option.
---@param args clap.Args
---@return lde.Package.InitOptions
function project.takeOptions(args)
	return {
		type = takeChoice(args, "type", TYPES) --[[@as "blank"|"library"?]],
		language = takeChoice(args, "language", LANGUAGES) --[[@as "lua"|"teal"?]],
		name = args:option("name"),
	}
end

--- Asks for what the options did not say.
---@param options lde.Package.InitOptions
function project.askOptions(options)
	if not prompt.isInteractive then return end
	options.type = options.type or prompt.choose("Project type", TYPES) --[[@as "blank"|"library"]]
	options.language = options.language or prompt.choose("Language", LANGUAGES) --[[@as "lua"|"teal"]]
end

---@param dir string
---@param options lde.Package.InitOptions
---@param label string
---@param nextStep string # What to type next.
function project.create(dir, options, label, nextStep)
	scaffold(dir, options)
	-- So that the first run does not have to download it.
	if options.language == "teal" then
		const isDone, err = pcall(|| -> require("lde-core.language.teal"):ensure())
		if not isDone then console.warning("Failed to install the Teal compiler: " .. errors.message(err)) end
	end
	console.success("Created " .. label, nextStep)
end

return project

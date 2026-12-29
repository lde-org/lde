const env = require("env")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const project = require("lde.util.new-project")
const prompt = require("lde.util.prompt")

---@param answer string
---@return string? problem
local function checkName(answer)
	if answer:find("[%s/\\]") then return "a name has no spaces and no slashes" end
	return fs.exists(answer) and "'" .. answer .. "' exists already" or nil
end

---@param args clap.Args
local function run(args)
	const options = project.takeOptions(args)
	local name = args:pop()
	if not name then
		if not prompt.isInteractive then errors.raise("Usage: lde new <name>") end
		name = prompt.ask("Project name", nil, checkName)
	end
	options.name = options.name or path.basename(name)
	if options.name == "tests" then
		errors.raise("The name 'tests' is reserved for the test fixtures directory; choose another project name")
	end
	if fs.exists(name) then
		errors.raise("Directory " .. name .. " already exists", {
			hint = name == "." and "Run `lde init` to make a package here." or ("Run `lde -C %s init` to make a package in it."):format(name),
		})
	end
	const parent = path.dirname(name)
	if parent ~= "" and parent ~= "." and not fs.isdir(parent) then
		errors.raise("Cannot create '" .. name .. "': parent directory does not exist")
	end

	project.askOptions(options)
	project.create(path.resolve(env.cwd(), name), options, name, "cd " .. name .. " && lde run")
end

---@type lde.Command
return {
	name = "new",
	usage = "lde new [<name>] [--type <blank|library>] [--language <lua|teal>] [--name <pkg>]",
	description = "Create a new project directory with a package skeleton. Prompts interactively for the project name, type, language, and package name; flags skip the prompts.",
	arguments = "<name>  Project name, also used as the directory name (prompted for when omitted)",
	options = project.options,
	run = run,
}

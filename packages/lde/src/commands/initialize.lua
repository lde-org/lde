--- `lde init`. A module cannot be named `init`.
const env = require("env")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const manifest = require("lde-core.package.manifest")
const project = require("lde.util.new-project")
const prompt = require("lde.util.prompt")

---@param args clap.Args
local function run(args)
	const options = project.takeOptions(args)
	const dir = path.resolve(env.cwd(), args:pop() or ".")
	if fs.exists(manifest.pathIn(dir)) then errors.raise("Directory already contains lde.json: " .. dir) end

	if not options.name then
		const default = path.basename(dir)
		options.name = prompt.isInteractive and prompt.ask("Package name", default) or default
	end
	project.askOptions(options)
	project.create(dir, options, options.name, "lde run")
end

---@type lde.Command
return {
	name = "init",
	usage = "lde init [<path>] [--type <blank|library>] [--language <lua|teal>] [--name <pkg>]",
	summary = "Make this directory a project",
	description = "Initialize a directory as an lde project (defaults to the current directory). Prompts for project type, language, and package name interactively, unless flags are given.",
	arguments = "<path>  Directory to initialize (default: current directory)",
	options = project.options,
	run = run,
}

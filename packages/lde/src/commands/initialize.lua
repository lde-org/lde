const env = require("env")
const fs = require("fs")
const path = require("path")

const console = require("lde-core.console")
const errors = require("lde-core.error")
const Package = require("lde-core.package")
const prompt = require("lde.util.prompt")

---@param args clap.Args
local function init(args)
	const opts = prompt.takeScaffoldOptions(args)
	local dir = args:pop() or env.cwd()

	-- Fail fast before asking when this is already a project.
	const configPath = path.join(dir, "lde.json")
	if fs.exists(configPath) or fs.exists(path.join(dir, "lpm.json")) then
		errors.raise("Directory already contains lde.json: " .. dir)
	end

	if not opts.name then
		const default = path.basename(dir)
		opts.name = default
		if prompt.isInteractive then opts.name = prompt.ask("Package name", default) or os.exit(1) end
	end
	prompt.askScaffoldOptions(opts)

	const package = Package.init(dir, opts)
	if package and opts.language then
		prompt.ensureCompiler(opts.language)
	end
	console.success("Created " .. opts.name, "lde run")

	return package
end

return init

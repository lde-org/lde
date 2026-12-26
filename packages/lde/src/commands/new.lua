const fs = require("fs")
const scaffold = require("lde-core.scaffold")
const console = require("lde-core.base.console")
const path = require("path")
const env = require("env")

const errors = require("lde-core.base.error")
local prompt = require("lde.util.prompt")

---@param args clap.Args
local function new(args)
	const opts = prompt.takeScaffoldOptions(args)
	local name = args:pop()
	if not name then
		if not prompt.isInteractive then errors.raise("Usage: lde new <name>") end
		name = prompt.ask("Project name", nil, function(answer)
			if answer:find("[%s/\\]") then return "a name has no spaces and no slashes" end
			return fs.exists(answer) and "'" .. answer .. "' exists already" or nil
		end)
		if not name then os.exit(1) end
	end
	opts.name = opts.name or path.basename(name)

	-- A package named 'tests' would collide with the target/tests fixtures.
	if opts.name == "tests" then
		errors.raise("The name 'tests' is reserved for the test fixtures directory; choose another project name")
	end

	if fs.exists(name) then
		errors.raise("Directory " .. name .. " already exists")
	end

	const parent = path.dirname(name)
	if parent ~= "" and parent ~= "." and not fs.isdir(parent) then
		errors.raise("Cannot create '" .. name .. "': parent directory does not exist")
	end

	prompt.askScaffoldOptions(opts)
	fs.mkdir(name)

	const package = scaffold(path.resolve(env.cwd(), name), opts)
	if package and opts.language then
		prompt.ensureCompiler(opts.language)
	end
	console.success("Created " .. name, "cd " .. name .. " && lde run")

	return package
end

return new

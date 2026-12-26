const errors = require("lde-core.base.error")
const fetchPackage = require("lde.util.fetch-package")
const installProject = require("lde.util.install")
const parseName = require("lde.util.package-name")
const project = require("lde.util.project")
const tool = require("lde-core.install.tool")

---@param args clap.Args
local function run(args)
	const source = { git = args:option("git"), path = args:option("path") } ---@type lde.PackageSource
	const isProduction = args:flag("production")
	const name = args:peek()
	if not name and not source.git and not source.path then
		return installProject(project.open(), { isProduction = isProduction })()
	end

	const pkg, err, hint = fetchPackage(args, source)
	if not pkg then errors.raise(err, { hint = hint }) end ---@cast pkg -nil
	project.prepare(pkg)
	const isRock = name and not source.git and not source.path and parseName(name)?.kind == "rock"
	-- The directory of a rock is a cache, so its program looks for it by name each time.
	tool.writeWrapper(pkg:getName(), not isRock and pkg.dir or nil, isRock and name or pkg:getName())
end

---@type lde.Command
return {
	name = "install",
	aliases = { "i" },
	usage = "lde install [<name>[@<version>]]",
	summary = "Install a program from a package",
	description = "Install the current project's dependencies, or install a tool to PATH via --git, --path, rocks:, or a git shorthand (gh:owner/repo).",
	options = {
		{ name = "--git", value = "url", text = "Install a tool from a git repository" },
		{ name = "--path", value = "dir", kind = "directory", text = "Install a tool from a local directory" },
		{ name = "--production", text = "Skip dev dependencies" },
	},
	run = run,
}

const env = require("env")

const compiled = require("lde.commands.x.compiled")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const errorsnippet = require("lde.util.errorsnippet")
const fetchPackage = require("lde.util.fetch-package")
const Package = require("lde-core.package")
const project = require("lde.util.project")
const runPackage = require("lde-core.run.package")

const USAGE = [[Usage: lde x <name>[@<version>] [--offline] [args...]
       lde x --git <repo-url> [package-name] [args...]
       lde x --path <dir> [package-name] [args...]
       lde x gh:owner/repo | gh:<pkg>@owner/repo (or github:/gitlab:/codeberg:) [args...] ]]

---@param args clap.Args
local function run(args)
	if not args:peek() then errors.raise(USAGE) end
	const source = { isOffline = args:flag("offline"), git = args:option("git"), path = args:option("path") } ---@type lde.PackageSource
	const pkg, err, hint = fetchPackage(args, source)
	if not pkg then errors.raise(err, { hint = hint }) end ---@cast pkg -nil
	-- A later one is for the program.
	if args:peek() == "--" then args:pop() end

	const programArgs, cwd = args:drain(), env.cwd()
	const current = Package.open()
	compiled.run(pkg, programArgs, cwd, current)
	project.prepare(pkg)
	const isDone, result = runPackage.file(pkg, nil, { args = programArgs, cwd = cwd, project = current })
	if not isDone then errorsnippet.raise(result, { dir = pkg:getDir(), pkg = pkg }) end
	if result ~= nil then
		const name = pkg:getName()
		console.warning("'" .. name .. "' returned a value, so it is probably a library and no program")
		console.hint("Run `lde add " .. name .. "` and use require('" .. name .. "') in your own code.")
	end
end

---@type lde.Command
return {
	name = "x",
	usage = "lde x <name>[@<version>] [--offline] [args...]",
	description = "Run a package from the registry, a git repo, or a local path without adding it as a dependency.",
	arguments = "<name>  Registry name, rocks:<name>, or a git shorthand (gh:owner/repo, gh:<pkg>@owner/repo for a monorepo package, github:owner/repo, codeberg:owner/repo, gitlab:owner/repo)",
	options = {
		{ name = "--git", value = "url", text = "Run a package cloned from a git repository" },
		{ name = "--path", value = "dir", kind = "directory", text = "Run a package from a local directory" },
		{ name = "--offline", text = "Resolve from the local cache only; fail instead of updating the registry" },
	},
	run = run,
}

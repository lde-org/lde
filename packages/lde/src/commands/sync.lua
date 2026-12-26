const env = require("env")
const fs = require("fs")

const build = require("lde-core.build")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const findPackages = require("lde.util.find-packages")
const installProject = require("lde.util.install")
const manifest = require("lde-core.package.manifest")
const Package = require("lde-core.package")
const project = require("lde.util.project")
const recordTimings = require("lde.util.timings-report")
const timings = require("lde-core.base.timings")

--- Outside of a package: all packages below this directory. What fails is reported at the end, as the others do not
--- depend on it.
---@param options { isProduction: boolean, isLocked: boolean? }
local function syncAll(options)
	const root = assert(env.cwd())
	const packages = findPackages(root)
	if #packages == 0 then project.open() end
	const failed = {} ---@type string[]
	for _, pkg in ipairs(packages) do
		-- A build script may use paths from its package.
		env.chdir(pkg:getDir())
		const isDone, err = pcall(function()
			const report = installProject(pkg, options, pkg:getName())
			build.run(pkg)
			report()
		end)
		env.chdir(root)
		if not isDone then
			failed[#failed + 1] = pkg:getName()
			console.error(pkg:getName() .. ": " .. errors.message(err))
		end
	end
	if #failed > 0 then
		errors.raise("Failed to sync " .. #failed .. " of " .. console.count(#packages, "package") .. ": " .. table.concat(failed, ", "))
	end
end

---@param args clap.Args
local function run(args)
	const options = { isLocked = args:flag("locked"), isProduction = args:flag("production") }
	const here = assert(env.cwd())
	if not fs.exists(manifest.pathIn(here)) and not Package.open(here) then
		if args:flag("timings") or args:flag("json") then errors.raise("--timings needs a package, and there is none here") end
		return syncAll(options)
	end
	const pkg = project.open()
	const isJson = args:flag("json")
	const writeTimings = (args:flag("timings") or isJson) and recordTimings(pkg, "sync", isJson) or nil

	-- The package is built after its dependencies, as its build script may run them.
	const report = installProject(pkg, options)
	const unit = timings.start("build " .. pkg:getName(), "build")
	build.run(pkg)
	timings.finish(unit)

	report()
	if writeTimings then writeTimings() end
end

---@type lde.Command
return {
	name = "sync",
	usage = "lde sync [--locked] [--production] [--timings [--json]]",
	summary = "Install what lde.json asks for",
	description = "Install the project's dependencies. In a directory without a package, those of all packages below it.",
	options = {
		{ name = "--locked", text = "Install only what is recorded in the lockfile" },
		{ name = "--production", text = "Skip dev dependencies" },
		{ name = "--timings", text = "Write a build timings HTML report to target/timings.html" },
		{ name = "--json", text = "With --timings: write the report as JSON (target/timings.json) instead of HTML" },
	},
	run = run,
}

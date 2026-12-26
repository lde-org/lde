const build = require("lde-core.build")
const installProject = require("lde.util.install")
const project = require("lde.util.project")
const recordTimings = require("lde.util.timings-report")
const timings = require("lde-core.base.timings")

---@param args clap.Args
local function run(args)
	const pkg = project.open()
	const isJson = args:flag("json")
	const writeTimings = (args:flag("timings") or isJson) and recordTimings(pkg, "sync", isJson) or nil

	-- The package is built after its dependencies, as its build script may run them.
	const report = installProject(pkg, { isLocked = args:flag("locked"), isProduction = args:flag("production") })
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
	description = "Install the project's dependencies.",
	options = {
		{ name = "--locked", text = "Install only what is recorded in the lockfile" },
		{ name = "--production", text = "Skip dev dependencies" },
		{ name = "--timings", text = "Write a build timings HTML report to target/timings.html" },
		{ name = "--json", text = "With --timings: write the report as JSON (target/timings.json) instead of HTML" },
	},
	run = run,
}

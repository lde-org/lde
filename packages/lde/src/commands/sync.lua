const build = require("lde-core.build")
const Package = require("lde-core.package")
const errors = require("lde-core.base.error")
const installProject = require("lde.util.install")

---@param args clap.Args
local function sync(args)
	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	const isJson = args:flag("json")
	const hasTimings = args:flag("timings") or isJson
	const writeTimings = hasTimings and require("lde.util.timings-report")(pkg, "sync", isJson) or nil

	-- The package is built after its dependencies, as its build script may run them.
	const report = installProject(pkg, { isLocked = args:flag("locked"), isProduction = args:flag("production") })
	const timings = hasTimings and require("lde-core.base.timings") or nil
	const unit = timings and timings.start("build " .. pkg:getName(), "build") or nil
	build.run(pkg)
	if timings and unit then timings.finish(unit) end

	report()
	if writeTimings then writeTimings() end
end

return sync

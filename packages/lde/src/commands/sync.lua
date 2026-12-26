const ansi = require("ansi")
const path = require("path")
const Package = require("lde-core.package")
const errors = require("lde-core.error")

---@param args clap.Args
local function sync(args)
	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	const wantJSON = args:flag("json")
	local timings = nil
	if args:flag("timings") or wantJSON then
		timings = require("lde-core.util.timings")
		timings.begin({
			command = "sync",
			package = pkg:getName(),
			version = require("lde-core.version"),
		})
	end

	const start = ansi.now()
	const opts = { summary = true, isLocked = args:flag("locked") }

	-- Errors propagate to the CLI boundary, which renders them cleanly. The package builds after
	-- its dependencies, as each dependency does after its own: a build script may run them.
	const runtime = pkg:installDependencies(nil, nil, nil, opts)
	const dev = args:flag("production") ? nil : pkg:installDevDependencies(opts)
	const rootBuild = timings ? timings.start("build " .. pkg:getName(), "build") : nil
	pkg:build()
	if timings and rootBuild then timings.finish(rootBuild) end

	if (runtime and runtime.hasChanged) or (dev and dev.hasChanged) then
		ansi.printf("{green}All dependencies installed successfully.")
	else
		local installs = (runtime?.installs ?? 0) + (dev?.installs ?? 0)
		local checked = (runtime?.checked ?? 0) + (dev?.checked ?? 0)
		if checked > 0 then
			const isCached = runtime?.isCached
			local format = isCached
				and "{gray}No changes in %d %s across %d %s (cached) (%s)"
				or "{gray}No changes in %d %s across %d %s (%s)"
			ansi.printf(format,
				installs, installs == 1 ? "install" : "installs",
				checked, checked == 1 ? "package" : "packages",
				ansi.formatElapsed(ansi.now() - start))
		end
	end

	if timings then
		const reportPath = path.join(pkg:getModulesDir(), wantJSON and "timings.json" or "timings.html")
		local okWrite, werr
		if wantJSON then
			okWrite, werr = timings.writeJSON(reportPath)
		else
			okWrite, werr = timings.writeHTML(reportPath)
		end
		if not okWrite then
			errors.raise("Failed to write timings report: " .. (werr or "unknown error"))
		end
		ansi.printf("{green}Timings report: {bold}%s", reportPath)
	end
end

return sync

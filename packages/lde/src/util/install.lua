--- `lde install` and `lde sync`: installs what a package needs, and says so.
const format = require("tui.format")

const console = require("lde-core.console")
const progress = require("lde-core.progress")

---@param pkg lde.Package
---@param options { isProduction: boolean, isLocked: boolean? }
---@return fun() report
local function install(pkg, options)
	const startedAt = progress.now()
	const installOptions = { summary = true, isLocked = options.isLocked }
	const runtime = pkg:installDependencies(nil, nil, nil, installOptions)
	const development = not options.isProduction and pkg:installDevDependencies(installOptions) or nil

	return function()
		const hasChanged = runtime?.hasChanged or development?.hasChanged
		const checked = (runtime?.checked ?? 0) + (development?.checked ?? 0)
		const elapsed = format.duration(progress.now() - startedAt)
		if hasChanged then
			console.success("Installed " .. console.count(checked, "package"), elapsed)
		else
			const facts = { console.count(checked, "package"), elapsed }
			-- Nothing had to be looked at: the lockfile and what is installed are the same as last time.
			if runtime?.isCached then facts[3] = "cached" end
			console.success("Up to date", table.concat(facts, "  "))
		end
	end
end

return install

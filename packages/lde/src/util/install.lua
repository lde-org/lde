--- `lde install` and `lde sync`: installs what a package needs, and says so.
const format = require("tui.format")

const install = require("lde-core.install")
const console = require("lde-core.base.console")
const progress = require("lde-core.base.progress")

---@param pkg lde.Package
---@param options { isProduction: boolean, isLocked: boolean? }
---@param label string? # Said in front, if there are several.
---@return fun() report
local function installProject(pkg, options, label)
	const prefix = label and label .. ": " or ""
	const startedAt = progress.now()
	const installOptions = { isSilent = true, isLocked = options.isLocked }
	const runtime = install.dependencies(pkg, installOptions)
	const development = not options.isProduction and install.devDependencies(pkg, installOptions) or nil

	return function()
		const hasChanged = runtime.hasChanged or development?.hasChanged
		const checked = runtime.count + (development?.count ?? 0)
		const elapsed = format.duration(progress.now() - startedAt)
		if hasChanged then
			console.success(prefix .. (label and "installed " or "Installed ") .. console.count(checked, "package"), elapsed)
		else
			const facts = { console.count(checked, "package"), elapsed }
			-- Nothing had to be looked at: the lockfile and what is installed are the same as last time.
			if runtime.isCached then facts[3] = "cached" end
			console.success(prefix .. (label and "up to date" or "Up to date"), table.concat(facts, "  "))
		end
	end
end

return installProject

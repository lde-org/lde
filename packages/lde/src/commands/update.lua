const format = require("tui.format")

const Package = require("lde-core.package")
const console = require("lde-core.console")
const errors = require("lde-core.error")
const progress = require("lde-core.progress")

---@param results table<string, { updated: boolean, message: string }>
---@param elapsed number
local function report(results, elapsed)
	const updated = {} ---@type string[]
	local checked = 0
	for name, result in pairs(results) do
		checked += 1
		if result.updated then updated[#updated + 1] = name end
	end
	table.sort(updated)

	for _, name in ipairs(updated) do console.changed(name, assert(results[name]).message) end
	if #updated == 0 then
		console.success("Nothing to update", console.count(checked, "package") .. "  " .. format.duration(elapsed))
	else
		console.success("Updated " .. console.count(#updated, "package"), format.duration(elapsed))
	end
end

---@param args clap.Args
local function update(args)
	const startedAt = progress.now()
	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	const name = args:pop()
	local results
	if name then
		const info = pkg:getDependencies()[name] or pkg:getDevDependencies()[name]
		if not info then errors.raise("Unknown dependency: " .. name) end
		results = pkg:updateDependencies({ [name] = info })
	else
		results = pkg:updateDependencies()
		for alias, result in pairs(pkg:updateDevDependencies()) do results[alias] = result end
	end
	report(results, progress.now() - startedAt)
end

return update

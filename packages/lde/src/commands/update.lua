const format = require("tui.format")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")
const project = require("lde.util.project")
const update = require("lde-core.install.update")

---@param results table<string, { updated: boolean, message: string }>
---@param elapsed string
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
		console.success("Nothing to update", console.count(checked, "package") .. "  " .. elapsed)
	else
		console.success("Updated " .. console.count(#updated, "package"), elapsed)
	end
end

---@param args clap.Args
local function run(args)
	const startedAt = progress.now()
	const pkg = project.open()
	const dependencies = {} ---@type table<string, lde.Dependency>
	for name, info in pairs(pkg:getDevDependencies()) do dependencies[name] = info end
	for name, info in pairs(pkg:getDependencies()) do dependencies[name] = info end

	const name = args:pop()
	local chosen = dependencies
	if name then
		const info = dependencies[name]
		if not info then errors.raise("Unknown dependency: " .. name) end ---@cast info -nil
		chosen = { [name] = info }
	end
	report(update(pkg, chosen), format.duration(progress.now() - startedAt))
end

---@type lde.Command
return {
	name = "update",
	usage = "lde update [<name>]",
	summary = "Move to newer versions",
	description = "Update dependencies to their latest versions.",
	arguments = "<name>  Only update this dependency",
	run = run,
}

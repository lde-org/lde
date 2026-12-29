const format = require("tui.format")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")
const lock = require("lde.util.lock")
const project = require("lde.util.project")
const update = require("lde-core.install.update")
const updateIndirect = require("lde-core.install.update.indirect")

---@param results table<string, lde.install.Update>
---@param indirect integer # How many of the others are looked up again.
---@param elapsed string
local function report(results, indirect, elapsed)
	const updated = {} ---@type string[]
	local checked = 0
	for name, result in pairs(results) do
		checked += 1
		if result.isUpdated then updated[#updated + 1] = name end
	end
	table.sort(updated)

	for _, name in ipairs(updated) do console.changed(name, assert(results[name]).message) end
	if indirect > 0 then console.success("Looked for newer versions of " .. console.count(indirect, "indirect package")) end
	if #updated == 0 then
		if indirect > 0 and checked == 0 then return end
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
		chosen = info and { [name] = info } or {}
	end
	-- One which only a dependency has asked for.
	const indirect = (not name or not dependencies[name]) and updateIndirect(pkg, name) or 0
	if name and not dependencies[name] and indirect == 0 then errors.raise("Unknown dependency: " .. name) end
	const results = update(pkg, chosen)
	lock(pkg)
	report(results, indirect, format.duration(progress.now() - startedAt))
end

---@type lde.Command
return {
	name = "update",
	usage = "lde update [<name>]",
	description = "Update dependencies, and those they have themselves, to their latest versions. The next `lde run`, `lde test` or `lde sync` installs them.",
	arguments = "<name>  Only update this dependency, which may be an indirect one",
	run = run,
}

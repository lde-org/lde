const console = require("lde-core.base.console")
const edit = require("lde-core.package.edit")
const errors = require("lde-core.base.error")
const project = require("lde.util.project")

---@param args clap.Args
local function run(args)
	const names = args:drain()
	if #names == 0 then errors.raise("Usage: lde remove <name>...") end

	const pkg = project.open()
	for _, name in ipairs(names) do
		const lists = edit.removeDependency(pkg, name)
		if #lists == 0 then
			console.warning("'" .. name .. "' is no dependency of this package")
		else
			console.removed(name, lists[1] == "devDependencies" and "dev" or nil)
		end
	end
end

---@type lde.Command
return {
	name = "remove",
	usage = "lde remove <name>...",
	description = "Remove a dependency from lde.json and the lockfile. The next install removes its files.",
	arguments = "<name>  Dependency key to remove",
	run = run,
}

--- `lde test --watch`: runs the tests again after each change.
const fs = require("fs")
const path = require("path")
const env = require("env")
const process = require("process")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const Package = require("lde-core.package")
const sleep = require("util.system").sleep

-- The watcher covers src/, tests/, and the package root (non-recursive, lde.json/build.lua only) so target/ churn never triggers a re-run.
---@param filters string[]
---@param coverage boolean?
local function runWatch(filters, coverage)
	local dirty = false
	const watchers = {}

	---@param dir string
	---@param recursive boolean
	---@param filter? fun(name: string): boolean
	local function addWatch(dir, recursive, filter)
		if not fs.isdir(dir) then return end
		const watcher = fs.watch(dir, function(_event, name)
			if not filter or filter(name) then dirty = true end
		end, { recursive = recursive })
		if not watcher then
			errors.raise("Failed to watch: " .. dir)
		end
		watchers[#watchers + 1] = watcher
	end

	const configFiles = function(name)
		return name == "lde.json" or name == "build.lua"
	end

	local package = Package.open()
	if package then
		addWatch(package:getSrcDir(), true)
		addWatch(path.join(package:getDir(), "tests"), true)
		addWatch(package:getDir(), false, configFiles)
	else
		for _, pkg in ipairs(require("lde.testing.packages")(env.cwd())) do
			addWatch(pkg:getSrcDir(), true)
			addWatch(pkg:getTestDir(), true)
			addWatch(pkg:getDir(), false, configFiles)
		end
	end

	if #watchers == 0 then
		errors.raise("No packages with tests found", {
			hint = "Add tests/*.test.lua to a package to get started.",
		})
	end

	local spawnArgs = { "test" }
	if coverage then spawnArgs[#spawnArgs + 1] = "--coverage" end
	for _, f in ipairs(filters) do spawnArgs[#spawnArgs + 1] = f end

	local function spawnChild()
		local execPath = env.execPath() ---@cast execPath -nil
		local child, err = process.spawn(execPath, spawnArgs, { stdout = "inherit", stderr = "inherit" })
		if not child then
			console.error(tostring(err))
		end
		return child
	end

	local child = spawnChild()

	while true do
		if child then child:wait() end
		console.info("Waiting for changes")

		dirty = false
		while not dirty do
			for _, watcher in ipairs(watchers) do watcher.poll() end
			if not dirty then sleep(100) end
		end

		console.clearScreen()
		child = spawnChild()
	end
end

return runWatch

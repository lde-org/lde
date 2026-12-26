--- `lde test --watch`: runs the tests again after each change.
const env = require("env")
const fs = require("fs")
const process = require("process")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const findPackages = require("lde.util.find-packages")
const Package = require("lde-core.package")
const sleep = require("util.system").sleep

const POLL_MILLISECONDS = 100

--- Looks at the sources, the tests, lde.json and build.lua, but not at target/, which changes in each run.
---@param pkg lde.Package
---@param onChange fun()
---@return fs.Watcher[]
local function watch(pkg, onChange)
	const watchers = {} ---@type fs.Watcher[]
	---@param dir string
	---@param options { recursive: boolean }
	---@param callback fun(event: string, name: string)
	local function add(dir, options, callback)
		if not fs.isdir(dir) then return end
		const watcher = fs.watch(dir, callback, options)
		if not watcher then errors.raise("Failed to watch: " .. dir) end
		watchers[#watchers + 1] = watcher
	end
	add(pkg:getSrcDir(), { recursive = true }, onChange)
	add(pkg:getTestDir(), { recursive = true }, onChange)
	add(pkg:getDir(), { recursive = false }, function(_, name)
		if name == "lde.json" or name == "build.lua" then onChange() end
	end)
	return watchers
end

--- Runs until it is killed.
---@param filters string[]
---@param hasCoverage boolean
local function runWatch(filters, hasCoverage)
	local hasChanged = false
	const package = Package.open()
	const watchers = {} ---@type fs.Watcher[]
	for _, pkg in ipairs(package and { package } or findPackages(env.cwd(), true)) do
		for _, watcher in ipairs(watch(pkg, function() hasChanged = true end)) do watchers[#watchers + 1] = watcher end
	end
	if #watchers == 0 then
		errors.raise("No packages with tests found", { hint = "Add tests/*.test.lua to a package to get started." })
	end

	const executable = assert(env.execPath(), "no executable path")
	const arguments = hasCoverage and { "test", "--coverage", "--", unpack(filters) } or { "test", "--", unpack(filters) }
	while true do
		const child, err = process.spawn(executable, arguments, { stdout = "inherit", stderr = "inherit" })
		if child then child:wait() else console.error(tostring(err)) end
		console.info("Waiting for changes")
		io.stdout:flush()

		-- What was changed while the tests ran counts as well, as they may not have seen it.
		while not hasChanged do
			sleep(POLL_MILLISECONDS)
			for _, watcher in ipairs(watchers) do watcher.poll() end
		end
		hasChanged = false
		console.clearScreen()
	end
end

return runWatch

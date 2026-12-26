--- `lde run --target web`: builds the app for the web and serves it to a browser on this machine.

const ansi = require("ansi")
const compile = require("lde-core.compile")
const console = require("lde-core.base.console")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")

const DEFAULT_PORT = 8080

---@param pkg lde.Package
---@param opts { port: integer?, watch: boolean }
local function runWeb(pkg, opts)
	-- In target/ like all that is built. A dot entry never ends up in a bundle.
	const served = path.join(pkg:getModulesDir(), ".lde-web")

	local function build()
		const app = compile(pkg, "web", { isServed = true })
		fs.rmdir(served)
		const ok, err = fs.move(app, served)
		if not ok then errors.raise("Failed to move the web app: " .. (err or "unknown error")) end
	end
	build()

	const server = require("lde.webserver").new(opts.port or DEFAULT_PORT, opts.port ~= nil)
	server.dir = served
	-- The app has its modules as <name>/X.lua. The user has them as src/X.lua.
	const prefix = pkg:getName() .. "/"
	server.describe = function(message)
		const hint = require("lde.util.modulehint")(message, pkg:getDir())
		message = message:gsub("%f[%w_%-./]%.?/?([%w_%-./]+%.lua):", function(file)
			if file:sub(1, #prefix) ~= prefix then return nil end
			const source = path.join(pkg:getSrcDir(), file:sub(#prefix + 1))
			return fs.exists(source) and path.join("src", file:sub(#prefix + 1)) .. ":" or nil
		end)
		return hint and message .. "\nhint: " .. hint or message
	end

	local hasChanged = false
	---@type fs.Watcher[]
	const watchers = {}
	if opts.watch then
		---@param dir string
		---@param only table<string, boolean>? # Names of files
		local function watch(dir, only)
			const watcher = fs.watch(dir, function(_, name)
				if not only or only[path.basename(name)] then hasChanged = true end
			end, { recursive = only == nil })
			if watcher then
				watchers[#watchers + 1] = watcher
			else
				console.warning("Cannot watch " .. console.path(dir))
			end
		end
		const config = pkg:readConfig()
		watch(pkg:getSrcDir())
		watch(pkg:getDir(), { ["lde.json"] = true, ["build.lua"] = true })
		for _, name in ipairs(config.web?.files or {}) do
			const file = path.join(pkg:getDir(), name)
			if fs.isdir(file) then watch(file) end
		end
		for _, dependency in pairs(config.dependencies or {}) do
			const source = dependency.path and path.join(path.resolve(pkg:getDir(), path.normalize(dependency.path)), "src")
			if source and fs.isdir(source) then watch(source) end
		end
	end

	console.success("Running at " .. ansi.colorize("cyan", "http://localhost:" .. server.port), #watchers > 0 and "watching for changes" or nil)
	io.stdout:flush()
	while true do
		server:poll()
		for _, watcher in ipairs(watchers) do watcher.poll() end
		if hasChanged then
			-- One change can be several events, and an editor may save more than one file.
			repeat
				hasChanged = false
				server:poll()
				for _, watcher in ipairs(watchers) do watcher.poll() end
			until not hasChanged
			const ok, err = pcall(build)
			if ok then
				console.success("Rebuilt")
				server:reload()
			else
				const message = "Build failed: " .. errors.message(err)
				console.error(message)
				server:fail(message)
			end
			io.stdout:flush()
		end
	end
end

return runWeb

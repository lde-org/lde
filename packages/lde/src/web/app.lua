--- `lde run --target web`: builds an app for browsers and serves it on this machine.
const ansi = require("ansi")
const fs = require("fs")
const path = require("path")

const compile = require("lde-core.compile")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const errorsnippet = require("lde.util.errorsnippet")
const Server = require("lde.web.server")

const DEFAULT_PORT = 8080

---@param pkg lde.Package
---@param dir string # Where the server looks for the app.
local function build(pkg, dir)
	const app = compile(pkg, "web", { isServed = true })
	fs.rmdir(dir)
	const isMoved, err = fs.move(app, dir)
	if not isMoved then errors.raise("Failed to move the web app: " .. tostring(err)) end
end

--- The app has its modules as <name>/X.lua. The user has them as src/X.lua.
---@param pkg lde.Package
---@param message string
---@return lde.ErrorDescription
local function describeError(pkg, message)
	const prefix = pkg:getName() .. "/"
	const described = message:gsub("%f[%w_%-./]%.?/?([%w_%-./]+%.lua):", function(file)
		if file:sub(1, #prefix) ~= prefix then return nil end
		const relative = file:sub(#prefix + 1)
		return fs.exists(path.join(pkg:getSrcDir(), relative)) and path.join("src", relative) .. ":" or nil
	end)
	const failure = errorsnippet.describe(described, { dir = pkg:getDir(), pkg = pkg })
	-- The page gets the answer, and any script in it can send a message which names another file.
	const place = failure.place and path.normalize(failure.place) or nil
	if place and (path.isAbsolute(place) or place:sub(1, 2) == "..") then
		-- The column says something about the text of the line, too.
		failure.snippet, failure.place = nil, place:match("^.-:%d+")
	end
	return failure
end

--- Watches the sources of the app and of the packages next to it.
---@param pkg lde.Package
---@param onChange fun()
---@return fs.Watcher[]
local function watchSources(pkg, onChange)
	const watchers = {} ---@type fs.Watcher[]
	---@param dir string
	---@param only table<string, true>? # Names of files, if not everything below it.
	local function watch(dir, only)
		const watcher = fs.watch(dir, function(_, name)
			if not only or only[path.basename(name)] then onChange() end
		end, { recursive = only == nil })
		if not watcher then return console.warning("Cannot watch " .. console.path(dir)) end
		watchers[#watchers + 1] = watcher
	end

	const config, dir = pkg:readConfig(), pkg:getDir()
	watch(pkg:getSrcDir())
	watch(dir, { ["lde.json"] = true, ["build.lua"] = true })
	for _, name in ipairs(config.web?.files or {}) do
		if fs.isdir(path.join(dir, name)) then watch(path.join(dir, name)) end
	end
	for _, dependency in pairs(config.dependencies or {}) do
		const source = dependency.path and path.join(path.resolve(dir, path.normalize(dependency.path)), "src")
		if source and fs.isdir(source) then watch(source) end
	end
	return watchers
end

--- Runs until it is interrupted.
---@param pkg lde.Package
---@param options { port: integer?, isWatched: boolean }
local function runApp(pkg, options)
	-- In target/ like all that is built. What starts with a dot is never part of a bundle.
	const dir = path.join(pkg:getModulesDir(), ".lde-web")
	build(pkg, dir)
	const server = Server.new({
		port = options.port or DEFAULT_PORT,
		isExact = options.port ~= nil,
		dir = dir,
		describe = message -> describeError(pkg, message),
	})

	local hasChanged = false
	const watchers = options.isWatched and watchSources(pkg, function() hasChanged = true end) or {}
	local function poll()
		server:poll()
		for _, watcher in ipairs(watchers) do watcher.poll() end
	end

	console.success("Running at " .. ansi.colorize("brightBlue", "http://localhost:" .. server.port),
		#watchers > 0 and "watching for changes" or nil)
	while true do
		io.stdout:flush()
		repeat poll() until hasChanged
		-- One change can be several events, and an editor may save more than one file.
		while hasChanged do
			hasChanged = false
			poll()
		end
		const isBuilt, err = pcall(build, pkg, dir)
		if isBuilt then
			console.success("Rebuilt")
			server:reload()
		else
			const message = "Build failed: " .. errors.message(err)
			console.error(message)
			server:fail(message)
		end
	end
end

return runApp

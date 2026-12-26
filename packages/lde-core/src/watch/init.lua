--- Runs a program again after each change of its files. With `isHot` that happens in the same Lua state, and only the
--- modules which have changed are loaded again.
const format = require("tui.format")

const Changes = require("lde-core.watch.changes")
const Session = require("lde-core.watch.session")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")

---@class lde.WatchOptions
---@field isHot boolean
---@field createState fun(): lua.State, lua.Table, fun() # The state, its globals, and what to call at the end.
---@field entry string # Absolute path of the program.
---@field entryLabel string # What it is called when it is reloaded itself.
---@field args string[]
---@field watchDirs { dir: string, recursive: boolean }[]
---@field sourceDir string? # Of a package,
---@field targetDir string? # and where it is built to.
---@field rebuild (fun(): boolean)? # Before each reload. The program stays as it is if this returns false.
---@field onError fun(err: string) # Shows an error of the program.

---@param seconds number
---@return string
local function formatTime(seconds)
	-- Most reloads take less than a millisecond, which would be shown as 0 ms.
	if seconds < 0.001 then return ("%.0f µs"):format(seconds * 1e6) end
	return seconds < 1 and ("%.1f ms"):format(seconds * 1000) or format.duration(seconds)
end

---@param session lde.watch.Session
---@param options lde.WatchOptions
---@return lde.watch.Outcome
local function runEntry(session, options)
	-- The program may never return, and all of this would stay in the buffer.
	io.stdout:flush()
	const outcome, detail = session:run()
	if outcome == "error" then
		options.onError(detail or "unknown error")
	elseif outcome == "exit" and detail ~= "0" then
		console.warning("The program ended with exit code " .. (detail or "?"))
	end
	io.stdout:flush()
	return outcome
end

--- A new state may need any file of the package. Outside of one, the directory also has what the program writes
--- itself, like a log, and it would run again forever.
---@param session lde.watch.Session
---@param options lde.WatchOptions
---@param isFresh boolean
---@param files string[]
---@return boolean
local function isRelevant(session, options, isFresh, files)
	if isFresh and options.sourceDir then return true end
	for _, file in ipairs(files) do
		if session:knows(file) or isFresh and (file:find("%.lua$") or file:find("%.tl$")) then return true end
	end
	return false
end

--- Runs until it is killed.
---@param options lde.WatchOptions
---@return never
local function watch(options)
	const changes = Changes.new(options.watchDirs)
	if not changes then errors.raise("There is no directory to watch") end
	local session = Session.open(options, changes)
	console.info("Watching " .. console.path(assert(options.watchDirs[1]).dir))
	local outcome = runEntry(session, options)

	local files = {} ---@type string[] # Also those from before, while the build was broken.
	while true do
		for _, file in ipairs(changes:take()) do files[#files + 1] = file end
		const startedAt = progress.now()
		-- After an error, modules may be loaded only halfway. C declarations cannot be made twice in one state.
		const isFresh = not options.isHot or outcome == "error"
		if not isRelevant(session, options, isFresh, files) then
			files = {}
			continue
		end

		console.clearScreen()
		if not options.isHot then console.info("Restarting") end
		if options.rebuild and not options.rebuild() then
			if options.isHot then console.error("The reload failed after " .. formatTime(progress.now() - startedAt)) end
			io.stdout:flush()
			continue
		end

		local names = options.entryLabel
		if isFresh then
			session:close()
			session = Session.open(options, changes)
		else
			names = session:reload(files)
			session:notify()
		end
		files = {}
		if options.isHot then console.success("Reloaded " .. names, formatTime(progress.now() - startedAt)) end
		outcome = runEntry(session, options)
	end
end

return watch

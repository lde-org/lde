--- One Lua state in which a program runs, maybe several times.
const env = require("env")
const path = require("path")

const guest = require("lde-core.watch.guest")
const runtime = require("lde-core.run.runtime")

--- Errors with these are none: they get out of the program.
const RELOAD_MARKER, EXIT_MARKER = "__lde_hot_reload__", "__lde_exit__"

---@class lde.watch.Session
---@field private options lde.WatchOptions
---@field private state lua.State
---@field private cleanup fun()
---@field private guest lde.watch.Guest
---@field private isRunning boolean
const Session = {}
Session.__index = Session

--- A module of a package is loaded from target/, but changed in src/. Teal runs as the Lua made of it.
---@param options lde.WatchOptions
---@param file string
---@return string
local function toKey(options, file)
	const absolute = path.resolve(env.cwd(), file)
	for _, dir in ipairs({ options.targetDir or false, options.sourceDir or false }) do
		if dir and absolute:sub(1, #dir + 1) == dir .. path.separator then
			return "src:" .. absolute:sub(#dir + 2):gsub("%.tl$", ".lua")
		end
	end
	return absolute
end

---@param options lde.WatchOptions
---@param changes lde.watch.Changes
---@return lde.watch.Session
function Session.open(options, changes)
	const state, _, cleanup = options.createState()
	const session = setmetatable({ options = options, state = state, cleanup = cleanup, isRunning = false }, Session)
	const host = { ---@type lde.watch.Host
		isHot = options.isHot,
		entryKey = toKey(options, options.entry),
		exitMarker = EXIT_MARKER,
		toKey = file -> toKey(options, file),
		poll = || -> session:poll(changes),
	}
	const functions = state:load(string.dump(guest), "@lde-watch"):eval(host) --[[@as lua.Table]]
	session.guest = {
		knows = functions:get("knows"), reload = functions:get("reload"),
		notify = functions:get("notify"), beginEntry = functions:get("beginEntry"),
	} --[[@as lde.watch.Guest]]
	return session
end

function Session:close()
	self.state:close()
	self.cleanup()
end

--- `package.hot.poll`, for a program with a loop of its own. After a change it does not return to the program.
--- A debug hook would need no call, but the JIT compiler is off with one.
---@private
---@param changes lde.watch.Changes
---@return false
function Session:poll(changes)
	if self.isRunning and changes:check(file -> self:knows(file)) then error(RELOAD_MARKER, 0) end
	return false
end

---@param file string
---@return boolean
function Session:knows(file) return self.guest.knows(toKey(self.options, file)) end

--- Drops the modules of these files. They are loaded again when the program runs again.
---@param files string[]
---@return string names
function Session:reload(files)
	const names = {} ---@type string[]
	const entryKey = toKey(self.options, self.options.entry)
	local hasEntry = false
	for _, file in ipairs(files) do
		const key = toKey(self.options, file)
		if key == entryKey then hasEntry = true else names[#names + 1] = self.guest.reload(key) end
	end
	if hasEntry or #names == 0 then names[#names + 1] = self.options.entryLabel end
	return table.concat(names, ", ")
end

--- Tells the program what was reloaded.
function Session:notify() self.guest.notify() end

---@alias lde.watch.Outcome "done" | "reload" | "exit" | "error"

---@return lde.watch.Outcome
---@return string? detail # The error, or the exit code.
function Session:run()
	const entry = self.options.entry
	const source, readError = runtime.readCompiledFile(entry)
	if not source then return "error", readError end
	const chunk = self.state:load(source, "@" .. entry)
	self.guest.beginEntry()
	self.isRunning = true
	const isDone, result = chunk:pcall(unpack(self.options.args))
	self.isRunning = false
	if isDone then return "done" end

	const message = tostring(result)
	if message:find(RELOAD_MARKER, 1, true) then return "reload" end
	const exitCode = message:match(EXIT_MARKER .. "(%d+)")
	if exitCode then return "exit", exitCode end
	return "error", message
end

return Session

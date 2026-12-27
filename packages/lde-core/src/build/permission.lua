--- Asks the user before a build script of somebody else runs a compiler or a command, and remembers the answer.
---
--- The answers are in a file which no build can write to, as each of them is locked in. What an answer is for is said
--- by `origin`, not by the package.
const env = require("env")
const fs = require("fs")
const path = require("path")

const dirs = require("lde-core.home.dirs")
const consent = require("lde-core.base.consent")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const lock = require("lde-core.base.lock")
const cache = require("lde-core.fetch.cache")
const origin = require("lde-core.build.origin")
const sandbox = require("lde-core.sandbox")

--- "run" for programs of any kind: a compiler can start others as well, so there is no point in telling them apart. Or
--- "env:" and the name of a variable.
---@alias lde.build.Action string

---@alias lde.build.Answer "once" | "always" | "decline"

--- What there is to decide.
---@class lde.build.Question
---@field origin lde.build.Origin
---@field action lde.build.Action
---@field description string # Of the action: "run make".
---@field isIsolated boolean # Whether the system locks in what it runs.

const permission = {}

local trusted = {} ---@type table<string, true>
local hasWarned = false
local hasDeclined = false -- Then this install fails, and there is no need to ask for the rest.
const granted = {} ---@type table<string, true> # Until lde ends.

--- Packages of the registry by their name, and others by what `origin` calls them. Only the project of the user can say
--- that, never a dependency.
---@param names string[]
function permission.setTrusted(names)
	trusted, hasDeclined = {}, false
	for _, name in ipairs(names) do trusted[name] = true end
end

---@return string
local function getFile() return path.join(dirs.getUserDir(), "approvals.json") end

---@return table<string, table<string, true>> # Which actions, by origin.
local function read()
	const content = json.asObject((json.read(getFile()) or {}).packages) or {}
	const approvals = {} ---@type table<string, table<string, true>>
	for id, actions in pairs(content) do
		const known = {} ---@type table<string, true>
		for action, isAllowed in pairs(json.asObject(actions) or {}) do known[action] = isAllowed == true and true or nil end
		approvals[id] = known
	end
	return approvals
end

---@param id string
---@param action lde.build.Action
local function remember(id, action)
	-- Two terminals may do this at the same time.
	const held = lock(getFile())
	const approvals = read()
	const known = approvals[id] or {}
	known[action] = true
	approvals[id] = known
	cache.write(getFile(), json.encode({ packages = approvals }))
	if jit.os ~= "Windows" then fs.chmod(getFile(), tonumber("600", 8) or 0) end
	held:unlock()
end

---@param from lde.build.Origin
---@param action lde.build.Action
---@param approvals table<string, table<string, true>>
---@return boolean
local function isAllowed(from, action, approvals)
	if consent.isTrustingAll then return true end
	const id = from.id
	if not id then return granted[from.place .. "\n" .. action] == true end
	return granted[id .. "\n" .. action] or trusted[id] or id:find("^registry:") and trusted[from.name]
		or (approvals[id] or {})[action] or false
end

--- Only what a terminal shows as it is: a name could hide the rest of the question otherwise.
---@param text string
---@return string
local function clean(text) return (text:gsub("[^\32-\126]", "?"):sub(1, 200)) end

--- GitHub, GitLab and all others set this.
---@return boolean
local function isCI()
	const value = env.var("CI")
	return value ~= nil and value ~= "" and value ~= "false" and value ~= "0"
end

--- In CI nobody can answer. What a build starts is locked in there, too, and sees no secrets. A variable may be one, and
--- the build could send it somewhere.
---
--- Where no system of its kind has a sandbox, CI would never work without a list of names. It says so instead.
---@param action lde.build.Action
---@param isConfined boolean
---@return boolean
local function isAllowedInCI(action, isConfined)
	if action ~= "run" or not isConfined or not isCI() then return false end
	if sandbox.isSupported() then return true end
	if sandbox.exists() then return false end
	if not hasWarned then
		hasWarned = true
		console.warning("This system has no sandbox, so what packages run while they are built can read all files and variables of this job")
	end
	return true
end

--- Raises an error if it is not allowed.
---@param package lde.Package
---@param action lde.build.Action
---@param isConfined boolean # Whether what it starts is locked in, if the system can do that.
---@param what string? # What it is about to run: "run make".
function permission.require(package, action, isConfined, what)
	const from = origin.of(package)
	-- What the user works on is their own.
	if not from or isAllowed(from, action, read()) then return end

	const shown = { id = from.id, name = clean(from.name), place = clean(from.place) }
	const description = clean(what or action == "run" and "run programs" or "read the variable " .. action:sub(5))
	const wants = shown.name .. " wants to " .. description
	const ask = consent.getAsker()
	if not ask then
		if isAllowedInCI(action, isConfined) then return end
		const entry = from.id and (from.id:find("^registry:") and shown.name or from.id)
		const byName = entry and (', or add "trusted": ["%s"] to your lde.json'):format(entry) or ""
		errors.raise(wants .. ", which nobody has allowed. Run this in a terminal to be asked" .. byName
			.. ". LDE_TRUST=1 allows it to every package.")
	end ---@cast ask -nil
	const answer = hasDeclined and "decline" or ask({
		origin = shown, action = action, description = description, isIsolated = isConfined and sandbox.isSupported(),
	})
	if answer == "always" and from.id then return remember(from.id, action) end
	if answer ~= "once" then
		hasDeclined = true
		errors.raise(wants .. ", and you declined")
	end
	granted[(from.id or from.place) .. "\n" .. action] = true
end

return permission

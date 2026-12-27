--- Asks the user before a build script of somebody else runs a compiler or a command, and remembers the answer.
---
--- The answers are in a file which no build can write to, as each of them is locked in. What an answer is for is said
--- by `origin`, not by the package.
const env = require("env")
const fs = require("fs")
const path = require("path")

const dirs = require("lde-core.home.dirs")
const consent = require("lde-core.base.consent")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const lock = require("lde-core.base.lock")
const cache = require("lde-core.fetch.cache")
const origin = require("lde-core.build.origin")
const sandbox = require("lde-core.sandbox")

--- "cc", "sh", "net", or "env:" and the name of a variable.
---@alias lde.build.Action string

---@alias lde.build.Answer "once" | "always" | "decline"

--- What there is to decide.
---@class lde.build.Question
---@field origin lde.build.Origin
---@field actions lde.build.Action[]
---@field descriptions string[] # Of the actions.
---@field isIsolated boolean # Whether the system locks in what it runs.
---@field isOffline boolean # And blocks the network.

const permission = {}

local trusted = {} ---@type table<string, true>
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
---@param actions lde.build.Action[]
local function remember(id, actions)
	-- Two terminals may do this at the same time.
	const held = lock(getFile())
	const approvals = read()
	const known = approvals[id] or {}
	for _, action in ipairs(actions) do known[action] = true end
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

---@param action lde.build.Action
---@return string
local function describe(action)
	if action == "cc" then return "run the C compiler" end
	if action == "sh" then return "run shell commands" end
	if action == "net" then return "use the network" end
	return "read the variable " .. action:sub(5)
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
---@param actions lde.build.Action[]
---@param isConfined boolean
---@return boolean
local function isHarmlessInCI(actions, isConfined)
	for _, action in ipairs(actions) do
		if action ~= "cc" and action ~= "sh" and action ~= "net" then return false end
	end
	return isConfined and isCI() and sandbox.isSupported()
end

--- Raises an error if one of the actions is not allowed.
---@param package lde.Package
---@param actions lde.build.Action[]
---@param isConfined boolean? # Whether what it starts is locked in, if the system can do that.
function permission.require(package, actions, isConfined)
	const from = origin.of(package)
	-- What the user works on is their own.
	if not from or #actions == 0 then return end
	const approvals = read()
	const missing, descriptions = {}, {} ---@type lde.build.Action[], string[]
	for _, action in ipairs(actions) do
		if not isAllowed(from, action, approvals) then
			missing[#missing + 1], descriptions[#descriptions + 1] = action, describe(action)
		end
	end
	if #missing == 0 then return end

	const shown = { id = from.id, name = clean(from.name), place = clean(from.place) }
	const wants = shown.name .. " wants to " .. table.concat(descriptions, " and to ")
	const ask = consent.getAsker()
	if not ask then
		if isHarmlessInCI(missing, isConfined == true) then return end
		const entry = from.id and (from.id:find("^registry:") and shown.name or from.id)
		const byName = entry and (', or add "trusted": ["%s"] to your lde.json'):format(entry) or ""
		errors.raise(wants .. ", which nobody has allowed. Run this in a terminal to be asked" .. byName
			.. ". LDE_TRUST=1 allows it to every package.")
	end ---@cast ask -nil
	local usesNetwork = false
	for _, action in ipairs(actions) do usesNetwork = usesNetwork or action == "net" end
	const answer = hasDeclined and "decline" or ask({
		origin = shown, actions = missing, descriptions = descriptions,
		isIsolated = isConfined == true and sandbox.isSupported(), isOffline = sandbox.isOffline() and not usesNetwork,
	})
	if answer == "always" and from.id then return remember(from.id, missing) end
	if answer ~= "once" then
		hasDeclined = true
		errors.raise(wants .. ", and you declined")
	end
	for _, action in ipairs(missing) do granted[(from.id or from.place) .. "\n" .. action] = true end
end

return permission

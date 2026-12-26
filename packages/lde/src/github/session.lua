--- The login at GitHub, stored in auth.json in the user's lde directory.
const fs = require("fs")
const path = require("path")

const dirs = require("lde-core.home.dirs")
const json = require("lde-core.base.json")

---@class lde.github.Session
---@field accessToken string
---@field refreshToken string?
---@field expiresAt number? # Unix time. Nothing if it never ends.
---@field refreshExpiresAt number?
---@field login string? # Name of the user.
---@field id number?

const VERSION = 1

--- Seconds. A token which ends while it is used is of no use.
const RESERVE = 60

const sessions = {}

---@return string
local function getFile() return path.join(dirs.getUserDir(), "auth.json") end

---@return lde.github.Session?
---@return string? err # Nothing if there is just no session.
function sessions.load()
	const file = getFile()
	if not fs.exists(file) then return nil end
	const stored = json.read(file)
	const session = stored and json.asObject(stored.github)
	const accessToken = session and json.asString(session.accessToken) or ""
	if not session or accessToken == "" then return nil, "The stored GitHub session is broken; run `lde login` again." end
	return {
		accessToken = accessToken,
		refreshToken = json.asString(session.refreshToken),
		expiresAt = tonumber(session.expiresAt),
		refreshExpiresAt = tonumber(session.refreshExpiresAt),
		login = json.asString(session.login),
		id = tonumber(session.id),
	}
end

---@param session lde.github.Session
function sessions.save(session)
	const file = getFile()
	fs.mkdirAll(path.dirname(file))
	if not fs.write(file, json.encode({ version = VERSION, github = session })) then
		require("lde-core.base.error").raise("Failed to write " .. file)
	end
	if jit.os ~= "Windows" then fs.chmod(file, 0x180) end -- rw-------
end

function sessions.clear() fs.delete(getFile()) end

---@param expiresAt number?
---@return boolean
function sessions.isOver(expiresAt)
	return expiresAt ~= nil and expiresAt - RESERVE <= os.time()
end

return sessions

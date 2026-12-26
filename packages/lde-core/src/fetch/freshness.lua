--- Whether something that was downloaded is still what the server has. Asking costs one small request, and is only
--- done now and then.
const fs = require("fs")
const util = require("util")

const json = require("lde-core.base.json")

const curl = util.lazy(|| -> require("curl-sys"))

const freshness = {}

---@class lde.fetch.Release
---@field checkedAt integer
---@field fingerprint string? # Of the file on the server. Nothing if it is not known.

---@param file string
---@param fingerprint string?
local function write(file, fingerprint)
	fs.write(file, json.encode({ checkedAt = os.time(), fingerprint = fingerprint }))
end

---@param url string
---@return string?
function freshness.getFingerprint(url) return (curl().fingerprint(url)) end

--- Notes which release was downloaded.
---@param file string # For what is known about it.
---@param fingerprint string?
function freshness.remember(file, fingerprint) write(file, fingerprint) end

---@param file string
---@param url string
---@param maxAge number # In seconds. Before that nobody is asked.
---@return boolean # False as well if the server cannot be reached.
function freshness.isOutdated(file, url, maxAge)
	const known = json.read(file)
	const checkedAt = known and tonumber(known.checkedAt) or 0
	if os.time() - checkedAt < maxAge then return false end
	const newest = freshness.getFingerprint(url)
	const fingerprint = json.asString(known?.fingerprint)
	if newest and newest ~= fingerprint then return true end
	-- Without a network it is not asked for again each time, either.
	write(file, fingerprint)
	return false
end

return freshness

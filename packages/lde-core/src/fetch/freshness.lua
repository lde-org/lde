--- Whether something that was downloaded is still what the server has. Asking costs one small request, and is only
--- done now and then.
const fs = require("fs")

const json = require("lde-core.base.json")
const http = require("lde-core.fetch.http")

const TIMEOUT_SECONDS = 10

const freshness = {}

---@class lde.fetch.Release
---@field checkedAt integer
---@field fingerprint string? # Of the file on the server. Nothing if it is not known.

--- Text which is another one when the file of a server has changed.
---@param response fetch.Response
---@return string?
function freshness.fingerprintOf(response)
	return response.headers.etag or response.headers["last-modified"]
end

---@param url string
---@return string?
function freshness.getFingerprint(url)
	-- The first byte is enough, as the answer says the rest.
	const response = http.request(url, { headers = { Range = "bytes=0-0" }, timeout = TIMEOUT_SECONDS })
	return response?.ok and freshness.fingerprintOf(response) or nil
end

--- Notes which release was downloaded, and that it is the newest one now.
---@param file string # For what is known about it.
---@param fingerprint string?
function freshness.remember(file, fingerprint)
	fs.write(file, json.encode({ checkedAt = os.time(), fingerprint = fingerprint }))
end

---@param file string
---@param maxAge number # In seconds.
---@return boolean isDue # Whether it is time to ask.
---@return string? fingerprint
local function read(file, maxAge)
	const known = json.read(file)
	const checkedAt = known and tonumber(known.checkedAt) or 0
	return os.time() - checkedAt >= maxAge, json.asString(known?.fingerprint)
end

---@param file string
---@param url string
---@param maxAge number # In seconds. Before that nobody is asked.
---@return boolean # False as well if the server cannot be reached.
function freshness.isOutdated(file, url, maxAge)
	const isDue, fingerprint = read(file, maxAge)
	if not isDue then return false end
	const newest = freshness.getFingerprint(url)
	if newest and newest ~= fingerprint then return true end
	-- Without a network it is not asked for again each time, either.
	freshness.remember(file, fingerprint)
	return false
end

--- Asks for a file, but only for one which is newer than what is known: one request, whatever the answer is.
---@param file string # For what is known about it.
---@param url string
---@param maxAge number # In seconds.
---@param isThere boolean # Without the file it is always asked for.
---@return fetch.Response? newer
---@return string? err
function freshness.getNewer(file, url, maxAge, isThere)
	const isDue, fingerprint = read(file, maxAge)
	if isThere and not isDue then return nil end
	const headers = {} ---@type table<string, string>
	if isThere and fingerprint then
		headers[fingerprint:find('"', 1, true) and "If-None-Match" or "If-Modified-Since"] = fingerprint
	end
	const response, err = http.request(url, { headers = headers })
	if response and response.ok then return response end
	freshness.remember(file, fingerprint)
	if not response then return nil, err end
	return nil, response.status ~= 304 and "HTTP " .. response.status or nil
end

return freshness

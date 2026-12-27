--- Downloads files, one or many at the same time. A file gets its name once all of it is there, so one that
--- exists is always complete, also if several processes download it.
const fs = require("fs")
const path = require("path")

const retry = require("util.retry")
const system = require("util.system")

const cache = require("lde-core.fetch.cache")
const http = require("lde-core.fetch.http")

--- Without a limit a server which stops to answer would block lde forever.
const TIMEOUT_SECONDS = 120
const WAIT_MILLISECONDS = 10

const download = {}

--- GitHub answers for an archive with another address, on a server of its own. To ask that one right away saves a
--- request, and a connection. The files are the same.
---@param url string
---@return string
local function skipRedirect(url)
	const repository, reference, kind = url:match("^https://github%.com/([^/]+/[^/]+)/archive/(.+)%.(tar%.gz)$")
	if repository then return "https://codeload.github.com/" .. repository .. "/" .. kind .. "/" .. reference end
	return url
end

--- The URL for an attempt. Should the shortcut not work, the next one goes the long way.
---@param url string
---@param attempt integer
---@return string
local function getUrl(url, attempt) return attempt == 1 and skipRedirect(url) or url end

--- Links to files of a release lead to servers which now and then refuse the first request, so the second one follows
--- at once, whatever the answer was.
---@param attempt integer # The one that failed.
---@param response fetch.Response?
---@return integer? milliseconds # nil if it is of no use to try again.
local function getWait(attempt, response)
	if attempt == 1 then return 0 end
	return retry.getWait(attempt - 1, response?.status)
end

---@param response fetch.Response?
---@param err string?
---@return string? err
local function findError(response, err)
	if not response then return err or "unknown error" end
	return not response.ok and "HTTP " .. response.status or nil
end

---@param file string
---@return string part # Where to download it to.
local function partOf(file)
	fs.mkdirAll(path.dirname(file))
	return file .. ".part" .. system.uniqueSuffix()
end

---@param part string
---@param file string
---@return string? err
local function moveIntoPlace(part, file)
	const err = cache.move(part, file)
	if not err then return nil end
	fs.delete(part)
	return "failed to write " .. file .. ": " .. err
end

---@param url string
---@param file string
---@param onProgress (fun(received: number, total: number?))?
---@param timeout integer? # In seconds.
---@return boolean? isDone
---@return string? err
function download.file(url, file, onProgress, timeout)
	const part = partOf(file)
	local attempt = 1
	while true do
		const response, requestError = http.request(getUrl(url, attempt),
			{ path = part, timeout = timeout or TIMEOUT_SECONDS, onProgress = onProgress })
		const err = findError(response, requestError)
		if not err then
			const moveError = moveIntoPlace(part, file)
			return moveError == nil, moveError
		end
		const wait = getWait(attempt, response)
		if not wait then return nil, err end
		system.sleep(wait)
		attempt += 1
	end
end

---@class lde.fetch.Transfer
---@field url string
---@field file string
---@field part string
---@field request fetch.Request
---@field attempt integer
---@field startsAt integer? # When it is tried again, if it waits for that.
---@field listeners (fun(err: string?))[]

--- Downloads which run at the same time.
---@class lde.fetch.Batch
---@field private transfers table<string, lde.fetch.Transfer> # By file, those which are not done.
const Batch = {}
Batch.__index = Batch

---@return lde.fetch.Batch
function download.batch()
	return setmetatable({ transfers = {} }, Batch)
end

---@param url string
---@param part string
---@param attempt integer
---@return fetch.Request
local function start(url, part, attempt)
	return http.getBatch():add(getUrl(url, attempt), { path = part, timeout = TIMEOUT_SECONDS })
end

--- Two which want the same file share one download.
---@param url string
---@param file string
---@param onDone fun(err: string?) # May add further downloads.
function Batch:add(url, file, onDone)
	const known = self.transfers[file]
	if known then
		table.insert(known.listeners, onDone)
		return
	end
	const part = partOf(file)
	self.transfers[file] = {
		url = url, file = file, part = part, request = start(url, part, 1), attempt = 1, listeners = { onDone },
	}
end

---@private
---@param transfer lde.fetch.Transfer
function Batch:settle(transfer)
	const request = transfer.request
	local err = findError(request.response, request.error)
	const wait = err and getWait(transfer.attempt, request.response)
	if wait then
		transfer.attempt += 1
		-- The others go on meanwhile. The clock only knows whole seconds, and the current one may be nearly over.
		if wait > 0 then
			transfer.startsAt = os.time() + math.ceil(wait / 1000) + 1
		else
			transfer.request = start(transfer.url, transfer.part, transfer.attempt)
		end
		return
	end
	if not err then err = moveIntoPlace(transfer.part, transfer.file) end
	self.transfers[transfer.file] = nil
	for _, listener in ipairs(transfer.listeners) do listener(err) end
end

---@private
---@return boolean hasFinished
function Batch:settleFinished()
	const finished = {} ---@type lde.fetch.Transfer[]
	for _, transfer in pairs(self.transfers) do
		if transfer.startsAt then
			if os.time() >= transfer.startsAt then
				transfer.startsAt = nil
				transfer.request = start(transfer.url, transfer.part, transfer.attempt)
			end
		elseif transfer.request.isDone then
			finished[#finished + 1] = transfer
		end
	end
	for _, transfer in ipairs(finished) do
		self:settle(transfer)
		-- A listener may unpack for a while. Servers would wait for the others meanwhile.
		http.getBatch():pump()
	end
	return #finished > 0
end

--- Until all is done, also what is added on the way.
---@param tick fun() # Called while it waits.
function Batch:run(tick)
	while next(self.transfers) do
		http.getBatch():pump()
		if not self:settleFinished() then http.getBatch():wait(WAIT_MILLISECONDS) end
		tick()
	end
end

--- Gives up what still runs.
function Batch:close()
	for _, transfer in pairs(self.transfers) do transfer.request:cancel() end
	self.transfers = {}
end

return download

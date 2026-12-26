--- Downloads files, one or many at the same time. A file gets its name once all of it is there, so one that
--- exists is always complete, also if several processes download it.
const fs = require("fs")
const path = require("path")
const util = require("util")

const system = require("util.system")

const curl = util.lazy(|| -> require("curl-sys"))

--- Without a limit a server which stops to answer would block lde forever.
const TIMEOUT_SECONDS = 120
--- Links to files of a release lead to servers which now and then refuse the first request.
const ATTEMPTS = 2
const MOVE_ATTEMPTS = 100

const download = {}

---@param file string
---@return string part # Where to download it to.
local function partOf(file)
	fs.mkdirAll(path.dirname(file))
	return file .. ".part" .. system.uniqueSuffix()
end

--- On Windows a virus scanner may hold a new file for a moment, which can not be renamed then.
---@param part string
---@param file string
---@return string? err
local function moveIntoPlace(part, file)
	local err
	for _ = 1, MOVE_ATTEMPTS do
		local isMoved
		isMoved, err = fs.move(part, file)
		if isMoved then return nil end
		if jit.os ~= "Windows" then break end
		system.sleep(20)
	end
	fs.delete(part)
	return "failed to write " .. file .. ": " .. tostring(err)
end

---@param url string
---@param file string
---@param onProgress curl.CurlProgressCallback?
---@return boolean? isDone
---@return string? err
function download.file(url, file, onProgress)
	const part = partOf(file)
	local isDone, err
	for _ = 1, ATTEMPTS do
		isDone, err = curl().download(url, part, { timeout = TIMEOUT_SECONDS, progress = onProgress })
		if isDone then
			err = moveIntoPlace(part, file)
			return err == nil, err
		end
	end
	fs.delete(part)
	return nil, err
end

---@class lde.fetch.Transfer
---@field url string
---@field file string
---@field part string
---@field index integer # In the results of curl.
---@field attempt integer
---@field listeners (fun(err: string?))[]

--- Downloads which run at the same time.
---@class lde.fetch.Batch
---@field private curl curl.CurlBatch? # Made by the first download.
---@field private transfers table<string, lde.fetch.Transfer> # By file, those which are not done.
---@field private settled integer
const Batch = {}
Batch.__index = Batch

---@return lde.fetch.Batch
function download.batch()
	return setmetatable({ transfers = {}, settled = 0 }, Batch)
end

---@private
---@param transfer lde.fetch.Transfer
function Batch:start(transfer)
	const batch = self.curl or assert(curl().batch())
	self.curl = batch
	transfer.index = batch:add(transfer.url, { path = transfer.part, timeout = TIMEOUT_SECONDS })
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
	const transfer = { url = url, file = file, part = partOf(file), index = 0, attempt = 1, listeners = { onDone } }
	self.transfers[file] = transfer
	self:start(transfer)
end

---@private
---@param transfer lde.fetch.Transfer
---@param result curl.BatchResult
function Batch:settle(transfer, result)
	if not result.ok and transfer.attempt < ATTEMPTS then
		transfer.attempt += 1
		return self:start(transfer)
	end
	local err ---@type string?
	if result.ok then
		err = moveIntoPlace(transfer.part, transfer.file)
	else
		fs.delete(transfer.part)
		err = result.err or "unknown error"
	end
	self.transfers[transfer.file] = nil
	for _, listener in ipairs(transfer.listeners) do listener(err) end
end

---@private
---@param batch curl.CurlBatch
function Batch:settleFinished(batch)
	self.settled = batch.doneCount
	const finished = {} ---@type lde.fetch.Transfer[]
	for _, transfer in pairs(self.transfers) do
		if batch.order[transfer.index].result then finished[#finished + 1] = transfer end
	end
	for _, transfer in ipairs(finished) do self:settle(transfer, assert(batch.order[transfer.index].result)) end
end

--- Until all is done, also what is added on the way.
---@param tick fun() # Called while it waits.
function Batch:run(tick)
	const batch = self.curl
	if not batch then return end
	while next(self.transfers) do
		const running = batch:pump()
		if running == 0 or batch.doneCount > self.settled then
			self:settleFinished(batch)
		else
			batch:wait(10)
		end
		tick()
	end
end

--- Gives up what still runs.
function Batch:close()
	if self.curl then self.curl:close() end
	for _, transfer in pairs(self.transfers) do fs.delete(transfer.part) end
	self.curl, self.transfers = nil, {}
end

return download

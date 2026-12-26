--- Stands in for the internet: nothing in the tests leaves this machine.
const curl = require("curl-sys")
const fs = require("fs")

---@class tests.Server
---@field fingerprints table<string, string?> # By URL.
---@field files table<string, string> # By URL.
---@field requests string[]
const server = { files = {}, requests = {}, fingerprints = {} }

---@param url string
---@return string content # A page about it if there is no such file, as real servers send.
---@return integer status
local function request(url)
	server.requests[#server.requests + 1] = url
	const content = server.files[url]
	return content or "<h1>Not Found</h1>", content and 200 or 404
end

---@param url string
curl.get = function(url)
	const content, status = request(url)
	return { status = status, body = content }
end

---@param url string
---@param file string
curl.download = function(url, file)
	const content, status = request(url)
	return fs.write(file, content), nil, status
end

---@param url string
curl.fingerprint = function(url) return server.fingerprints[url] end

---@class tests.Transfer
---@field url string
---@field file string
---@field result { ok: boolean, err: string?, status: number? }?

curl.batch = function()
	const batch = { order = {}, doneCount = 0 } ---@type { order: tests.Transfer[], doneCount: integer, [string]: unknown }
	---@param url string
	---@param options { path: string }
	function batch:add(url, options)
		self.order[#self.order + 1] = { url = url, file = options.path }
		return #self.order
	end
	--- One is done each time, the last first.
	function batch:pump()
		for index = #self.order, 1, -1 do
			const transfer = assert(self.order[index])
			if not transfer.result then
				const isDone, err, status = curl.download(transfer.url, transfer.file)
				transfer.result = { ok = isDone == true, err = err, status = status }
				self.doneCount += 1
				return 1
			end
		end
		return 0
	end
	function batch:wait() end
	function batch:close() end
	return batch
end

return server

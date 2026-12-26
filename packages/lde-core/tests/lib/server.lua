--- Stands in for the internet: nothing in the tests leaves this machine.
const curl = require("curl-sys")
const fs = require("fs")

---@class tests.Server
---@field files table<string, string> # By URL.
---@field requests string[]
const server = { files = {}, requests = {} }

---@param url string
---@return string? content
---@return string? err
local function request(url)
	server.requests[#server.requests + 1] = url
	const content = server.files[url]
	return content, not content and "HTTP 404" or nil
end

---@param url string
curl.get = function(url)
	const content = request(url)
	return { status = content and 200 or 404, body = content or "" }
end

---@param url string
---@param file string
curl.download = function(url, file)
	const content, err = request(url)
	if not content then return nil, err end
	return fs.write(file, content)
end

---@class tests.Transfer
---@field url string
---@field file string
---@field result { ok: boolean, err: string? }?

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
				const isDone, err = curl.download(transfer.url, transfer.file)
				transfer.result = { ok = isDone == true, err = err }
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

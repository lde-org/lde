--- Stands in for the internet: nothing in the tests leaves this machine.
const fetch = require("fetch")
const fs = require("fs")

---@class tests.Server
---@field fingerprints table<string, string?> # By URL.
---@field files table<string, string> # By URL.
---@field requests string[]
---@field failures table<string, integer?> # How often a URL still answers that it is not available.
const server = { files = {}, requests = {}, fingerprints = {}, failures = {} }

---@param url string
---@return string content # A page about it if there is no such file, as real servers send.
---@return integer status
local function send(url)
	server.requests[#server.requests + 1] = url
	const failures = server.failures[url] or 0
	if failures > 0 then
		server.failures[url] = failures - 1
		return "<h1>Unavailable</h1>", 503
	end
	const content = server.files[url]
	return content or "<h1>Not Found</h1>", content and 200 or 404
end

---@param request fetch.Request
local function answer(request)
	const url, file = request.url, request.options.path
	const fingerprint = server.fingerprints[url]
	const headers = request.options.headers or {}
	local content, status = send(url)
	if fingerprint and headers["If-None-Match"] == fingerprint then content, status = "", 304 end
	const isSuccess = status == 200
	if file and isSuccess then fs.write(file, content) end
	request.isDone = true
	request.response = {
		status = status, ok = isSuccess, headers = fingerprint and { etag = fingerprint } or {}, body = file and "" or content, url = url,
	}
end

--- One is done each time, the last first.
---@param self fetch.Batch
---@return integer running
local function pump(self)
	const request = table.remove(self.active)
	if request then answer(request) end
	return #self.active
end

fetch.batch = function()
	---@param self fetch.Batch
	---@param url string
	---@param options fetch.Options?
	---@return fetch.Request
	local function add(self, url, options)
		const request = { url = url, options = options or {}, isDone = false, received = 0, told = 0, cancel = || -> nil } --[[@as fetch.Request]]
		table.insert(self.active, request)
		return request
	end
	return { active = {}, add = add, pump = pump, wait = || -> nil, close = || -> nil } --[[@as fetch.Batch]]
end

return server

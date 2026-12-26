--- All requests of lde. They share their connections: to open one takes three round trips to the server, and most of
--- what lde downloads is from two or three of them.
const util = require("util")

const fetch = util.lazy(|| -> require("fetch"))

const WAIT_MILLISECONDS = 10

const http = {}

local shared ---@type fetch.Batch?

---@return fetch.Batch
function http.getBatch()
	const batch = shared or fetch().batch()
	shared = batch
	return batch
end

--- Waits for an answer. What else is on its way goes on meanwhile.
---@param url string
---@param options fetch.Options?
---@return fetch.Response? response # Also one which says that there was an error, see its `ok`.
---@return string? err
function http.request(url, options)
	const batch = http.getBatch()
	const request = batch:add(url, options)
	batch:pump()
	while not request.isDone do
		batch:wait(WAIT_MILLISECONDS)
		batch:pump()
	end
	return request.response, request.error
end

--- Only takes a success for an answer.
---@param url string
---@param options fetch.Options?
---@return fetch.Response? response
---@return string? err
function http.get(url, options)
	const response, err = http.request(url, options)
	if not response then return nil, err end
	if not response.ok then return nil, "HTTP " .. response.status end
	return response
end

return http

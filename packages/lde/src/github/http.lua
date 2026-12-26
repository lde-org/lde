--- Requests to GitHub. All of its answers are JSON objects.
const curl = require("curl-sys")
const json = require("lde-core.base.json")
const version = require("lde-core.base.version")

const TIMEOUT_SECONDS = 30

const http = {}

---@class lde.github.Response
---@field status integer # 0 if there was no answer.
---@field body string
---@field data table<string, unknown> # Empty if the body is no object.
---@field error string? # Why it failed, if it did.

---@param method "GET" | "POST"
---@param url string
---@param headers table<string, string>
---@param body string?
---@return lde.github.Response
function http.send(method, url, headers, body)
	headers["User-Agent"] = "lde/" .. version
	const answer, err = curl.request({ method = method, url = url, headers = headers, body = body, timeout = TIMEOUT_SECONDS })
	if not answer then
		return { status = 0, body = "", data = {}, error = err or "request to " .. url .. " failed" }
	end
	const data = json.decode(answer.body or "") or {}
	const isFailure = answer.status < 200 or answer.status >= 300
	const explanation = json.asString(data.error_description) or json.asString(data.error) or json.asString(data.message)
	return {
		status = answer.status, body = answer.body or "", data = data,
		error = isFailure and (explanation or "GitHub returned HTTP " .. answer.status) or nil,
	}
end

---@param fields table<string, string>
---@return string
local function encodeForm(fields)
	const parts = {} ---@type string[]
	for name, value in pairs(fields) do
		parts[#parts + 1] = name .. "=" .. value:gsub("[^%w%-_%.~]", char -> ("%%%02X"):format(char:byte()))
	end
	table.sort(parts)
	return table.concat(parts, "&")
end

---@param url string
---@param fields table<string, string>
---@return lde.github.Response
function http.postForm(url, fields)
	return http.send("POST", url, {
		["Accept"] = "application/json", ["Content-Type"] = "application/x-www-form-urlencoded",
	}, encodeForm(fields))
end

return http

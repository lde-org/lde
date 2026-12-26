--- GitHub's REST API, as one user or as nobody.
const auth = require("lde.github.auth")
const errors = require("lde-core.base.error")
const http = require("lde.github.http")
const json = require("lde-core.base.json")

const DEFAULT_URL = "https://api.github.com"

---@class lde.github.Api
---@field session lde.github.Session? # Nothing for requests without a user.
---@field private url string
---@field private isLoginOptional boolean
---@field private hasRefreshed boolean
const Api = {}
Api.__index = Api

---@param url string?
---@param session lde.github.Session?
---@param isLoginOptional boolean # Go on as nobody if GitHub does not accept the session.
---@return lde.github.Api
function Api.new(url, session, isLoginOptional)
	return setmetatable({
		url = (url or DEFAULT_URL):gsub("/+$", ""),
		session = session,
		isLoginOptional = isLoginOptional,
		hasRefreshed = false,
	}, Api)
end

--- Gets a new token after GitHub refused this one.
---@private
function Api:renew()
	const session = assert(self.session)
	if self.isLoginOptional then
		self.session = nil
		return
	end
	const fresh, err = auth.refresh(session)
	if self.hasRefreshed or not fresh then
		errors.raise("GitHub authentication failed: " .. (err or "the new token was refused as well") .. "; run `lde login` again.")
	end
	self.session, self.hasRefreshed = fresh, true
end

---@param method "GET" | "POST"
---@param path string
---@param body table<string, unknown>?
---@param accept string?
---@return lde.github.Response
function Api:send(method, path, body, accept)
	const session = self.session
	const headers = {
		["Accept"] = accept or "application/vnd.github+json", ["X-GitHub-Api-Version"] = "2022-11-28",
	} ---@type table<string, string>
	if session then headers["Authorization"] = "Bearer " .. session.accessToken end
	if body then headers["Content-Type"] = "application/json" end
	const answer = http.send(method, self.url .. path, headers, body and json.encode(body) or nil)
	if answer.status ~= 401 or not session then return answer end
	self:renew()
	return self:send(method, path, body, accept)
end

---@param path string
---@param what string # For the error: "could not <what>".
---@return table<string, unknown>
function Api:get(path, what)
	const answer = self:send("GET", path)
	if answer.error then errors.raise("Could not " .. what .. ": " .. answer.error) end
	return answer.data
end

---@param path string
---@param body table<string, unknown>
---@param what string
---@return table<string, unknown>
function Api:post(path, body, what)
	const answer = self:send("POST", path, body)
	if answer.error then errors.raise("Could not " .. what .. ": " .. answer.error) end
	return answer.data
end

--- Reads a JSON file of a repository. Unlike raw.githubusercontent.com, it is never an old copy.
---@param repository string # "owner/name"
---@param branch string
---@param file string
---@return table<string, unknown>? # Nothing if there is no such file.
function Api:readJson(repository, branch, file)
	const place = "/repos/" .. repository .. "/contents/" .. file .. "?ref=" .. branch
	const answer = self:send("GET", place, nil, "application/vnd.github.raw+json")
	if answer.status == 404 then return nil end
	if answer.error then errors.raise("Could not read " .. file .. " of the registry: " .. answer.error) end
	const content, err = json.decode(answer.body)
	if not content then errors.raise(file .. " of the registry is broken: " .. (err or "")) end
	return content
end

return Api

--- Logs in to GitHub with a code which the user types there, the "device flow". This needs no secret. A token lasts
--- some hours, and is exchanged for a new one for half a year.
const env = require("env")

const errors = require("lde-core.base.error")
const getConfig = require("lde-core.home.config")
const http = require("lde.github.http")
const json = require("lde-core.base.json")
const sessions = require("lde.github.session")
const system = require("util.system")

const CLIENT_ID = "Ov23li0SXnUlPdSlV5nQ"
const CODE_URL = "https://github.com/login/device/code"
const TOKEN_URL = "https://github.com/login/oauth/access_token"
const USER_URL = "https://api.github.com/user"
const GRANT = "urn:ietf:params:oauth:grant-type:device_code"

const auth = {}

--- What the user has to type, and where.
---@class lde.github.DeviceCode
---@field url string
---@field userCode string

---@return string
local function getClientId()
	const fromEnvironment = env.var("LDE_GITHUB_CLIENT_ID")
	if fromEnvironment and fromEnvironment ~= "" then return fromEnvironment end
	return getConfig().github?.clientId or CLIENT_ID
end

---@param data table<string, unknown> # The answer of GitHub.
---@return lde.github.Session? # Nothing if there is no token in it.
local function readSession(data)
	const accessToken = json.asString(data.access_token)
	if not accessToken or accessToken == "" then return nil end
	const lifetime, refreshLifetime = tonumber(data.expires_in), tonumber(data.refresh_token_expires_in)
	return {
		accessToken = accessToken,
		refreshToken = json.asString(data.refresh_token),
		expiresAt = lifetime and os.time() + lifetime or nil,
		refreshExpiresAt = refreshLifetime and os.time() + refreshLifetime or nil,
	}
end

--- Asks again and again until the user has typed the code.
---@param deviceCode string
---@param interval number # Seconds between two questions.
---@param lifetime number # Of the code, in seconds.
---@return lde.github.Session
local function waitForToken(deviceCode, interval, lifetime)
	const deadline = os.time() + lifetime
	while os.time() < deadline do
		system.sleep(interval * 1000)
		const answer = http.postForm(TOKEN_URL, { client_id = getClientId(), device_code = deviceCode, grant_type = GRANT })
		const session, state = readSession(answer.data), answer.data.error
		if session then return session end
		if state == "slow_down" then
			interval += 5
		elseif state == "access_denied" then
			errors.raise("Authorization was denied.")
		elseif state == "expired_token" then
			break
		elseif state ~= "authorization_pending" then
			errors.raise("GitHub login failed: " .. (answer.error or json.asString(state) or "no token in the answer"))
		end
	end
	errors.raise("The code was not entered in time; run `lde login` again.")
end

---@param show fun(device: lde.github.DeviceCode)
---@return lde.github.Session
function auth.login(show)
	const answer = http.postForm(CODE_URL, { client_id = getClientId(), scope = "public_repo offline_access" })
	const data = answer.data
	const deviceCode, userCode = json.asString(data.device_code), json.asString(data.user_code)
	const url = json.asString(data.verification_uri)
	if answer.error or not deviceCode or not userCode or not url then
		errors.raise("GitHub login failed: " .. (answer.error or json.asString(data.error) or "no code in the answer"))
	end
	show({ url = url, userCode = userCode })

	const interval = math.max(1, tonumber(data.interval) or 5)
	const session = waitForToken(deviceCode, interval, tonumber(data.expires_in) or 900)
	const user = http.send("GET", USER_URL, { ["Authorization"] = "Bearer " .. session.accessToken })
	if user.error then errors.raise("Could not read who you are on GitHub: " .. user.error) end
	session.login, session.id = json.asString(user.data.login), tonumber(user.data.id)
	sessions.save(session)
	return session
end

--- Exchanges a token for a new one.
---@param session lde.github.Session
---@return lde.github.Session?
---@return string? err
function auth.refresh(session)
	const refreshToken = session.refreshToken
	if not refreshToken or refreshToken == "" or sessions.isOver(session.refreshExpiresAt) then
		return nil, "Your GitHub session expired; run `lde login` again."
	end
	const answer = http.postForm(TOKEN_URL, {
		client_id = getClientId(), grant_type = "refresh_token", refresh_token = refreshToken,
	})
	const fresh = readSession(answer.data)
	if not fresh then
		const reason = answer.error or json.asString(answer.data.error) or "no token in the answer"
		return nil, "Could not refresh your GitHub session (" .. reason .. "); run `lde login` again."
	end
	fresh.login, fresh.id = session.login, session.id
	fresh.refreshToken = fresh.refreshToken or refreshToken
	fresh.refreshExpiresAt = fresh.refreshExpiresAt or session.refreshExpiresAt
	sessions.save(fresh)
	return fresh
end

--- The stored session, with a token which is still good.
---@return lde.github.Session
function auth.require()
	const session, err = sessions.load()
	if not session then errors.raise(err or "Not logged in to GitHub. Run `lde login` first.") end
	if not sessions.isOver(session.expiresAt) then return session end
	const fresh, refreshError = auth.refresh(session)
	if not fresh then errors.raise(refreshError) end
	return fresh
end

return auth

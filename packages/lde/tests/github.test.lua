const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const json = require("lde-core.base.json")
const path = require("path")
const http = require("lde-core.fetch.http")
const system = require("util.system")

env.set("LDE_HOME", path.join(env.tmpdir(), "home"))
system.sleep = function() end

---@class tests.Request
---@field method string
---@field path string
---@field headers table<string, string>
---@field body table<string, unknown>?

---@alias tests.Answer table<string, unknown> | (fun(request: tests.Request): table<string, unknown>, integer?)

local requests = {} ---@type tests.Request[]
local answers = {} ---@type table<string, tests.Answer?> # By "METHOD path".

-- Nothing leaves this machine.
---@param url string
---@param options fetch.Options
http.request = function(url, options)
	const place = url:gsub("^https://[^/]+", ""):gsub("%?ref=.*$", "")
	const request = {
		method = options.method, path = place, headers = options.headers,
		body = json.decode(options.body or "") or { form = options.body },
	} --[[@as tests.Request]]
	requests[#requests + 1] = request
	const answer = answers[request.method .. " " .. place]
	if not answer then return { status = 404, ok = false, headers = {}, body = '{"message":"Not Found"}', url = url } end
	local data, status = {}, 200 ---@type table<string, unknown>, integer?
	if type(answer) == "function" then data, status = answer(request) else data = answer end
	status = status or 200
	return { status = status, ok = status < 300, headers = {}, body = json.encode(data), url = url }
end

const auth = require("lde.github.auth")
const errors = require("lde-core.base.error")
const portfiles = require("lde.github.portfile")
const publish = require("lde.github.publish")
const sessions = require("lde.github.session")

const REGISTRY = "/repos/lde-org/registry"
const COMMIT = ("ab"):rep(20) ---@type string

---@param run fun()
---@return string
local function errorOf(run)
	const isDone, err = pcall(run)
	test.falsy(isDone, "it must fail")
	return errors.message(err)
end

test.afterEach(function()
	requests, answers = {}, {}
	sessions.clear()
end)

test.it("logs in with a code, however often GitHub has to be asked", function()
	const states = { "authorization_pending", "slow_down" }
	answers["POST /login/device/code"] = { device_code = "d", user_code = "ABCD", verification_uri = "https://x", interval = 1, expires_in = 900 }
	answers["POST /login/oauth/access_token"] = function()
		const state = table.remove(states, 1)
		return state and { error = state } or { access_token = "token", refresh_token = "again", expires_in = 3600 }
	end
	answers["GET /user"] = request -> { login = request.headers.Authorization == "Bearer token" and "me" or "nobody", id = 7 }
	local shown ---@type lde.github.DeviceCode?
	auth.login(function(device) shown = device end)
	test.deepEqual(shown, { url = "https://x", userCode = "ABCD" })
	const session = assert(sessions.load())
	test.match(session, { accessToken = "token", refreshToken = "again", login = "me", id = 7 })
	if jit.os ~= "Windows" then
		const stat = assert(fs.stat(path.join(env.tmpdir(), "home", "auth.json")))
		test.truthy(stat)
	end

	answers["POST /login/oauth/access_token"] = { error = "access_denied" }
	test.includes(errorOf(|| -> auth.login(function() end)), "denied")
end)

test.it("exchanges a token which is about to end", function()
	test.includes(errorOf(auth.require), "Run `lde login` first")
	answers["POST /login/oauth/access_token"] = { access_token = "fresh", expires_in = 3600 }
	sessions.save({ accessToken = "old", refreshToken = "again", expiresAt = os.time() + 30, login = "me", id = 7 })
	test.equal(auth.require().accessToken, "fresh")
	test.match(assert(sessions.load()), { accessToken = "fresh", refreshToken = "again", login = "me" })

	sessions.save({ accessToken = "old", refreshToken = "again", expiresAt = 1, refreshExpiresAt = 1 })
	test.includes(errorOf(auth.require), "lde login")
	fs.write(path.join(env.tmpdir(), "home", "auth.json"), "{")
	test.includes(errorOf(auth.require), "broken")
end)

---@param fields {}?
---@return lde.Package.Config
local function config(fields)
	const values = { name = "pkg", version = "1.1.0" } ---@type table<string, unknown>
	for key, value in pairs(fields or {}) do values[key] = value end
	return values --[[@as lde.Package.Config]]
end

test.it("a new version keeps everything about the others", function()
	const existing = {
		name = "pkg", git = "https://x/old", branch = "main", tags = { "old" }, revoked = { "0.9.0" }, license = "MIT",
		versions = { ["0.10.0"] = "a", ["0.9.0"] = "b", ["1.0.0"] = { commit = "c", extra = true } },
	} --[[@as lde.Portfile]]
	const same = assert(portfiles.addVersion(existing, config(), { commit = COMMIT, git = "https://x/OLD.git", branch = "main" }))
	test.equal(same.versions?.["1.1.0"], COMMIT, "nothing about it is special")
	test.deepEqual(same.versions?.["1.0.0"], { commit = "c", extra = true })
	test.deepEqual({ same.tags, same.revoked, same.license }, { { "old" }, { "0.9.0" }, "MIT" })
	const text = json.encode(same)
	test.truthy(text:find('"0.9.0": "b".*"0.10.0".*"1.0.0".*"1.1.0"'), text)

	const moved = assert(portfiles.addVersion(existing, config({ tags = { "New", "new", "a" } }), {
		commit = COMMIT, git = "https://x/new", branch = "dev", sha256 = "f",
	}))
	test.deepEqual(moved.versions?.["1.1.0"], { commit = COMMIT, git = "https://x/new", branch = "dev", sha256 = "f" })
	test.equal(moved.git, "https://x/old")
	test.deepEqual(moved.tags, { "a", "new" })
	const archived = assert(portfiles.addVersion(nil, config({ dependencies = {
		used = { version = "^1.0" }, rock = { luarocks = "rock", version = "1" }, near = { path = "../near" },
	} }), { archive = "https://x/a.tar.gz", sha256 = "f", size = 3 }))
	test.deepEqual(archived.versions, { ["1.1.0"] = { archive = "https://x/a.tar.gz", sha256 = "f", size = 3 } })
	test.deepEqual(archived.dependencies, { used = "^1.0" })
end)

test.it("a published version cannot become another one", function()
	const existing = { name = "pkg", versions = { ["1.1.0"] = COMMIT, ["2.0.0"] = { archive = "u", sha256 = "f" } } } --[[@as lde.Portfile]]
	test.equal(portfiles.addVersion(existing, config(), { commit = COMMIT:upper(), sha256 = "f" }), nil)
	test.includes(errorOf(|| -> portfiles.addVersion(existing, config(), { commit = ("c"):rep(40) })), "with commit abababa")
	const second = config({ version = "2.0.0" })
	test.equal(portfiles.addVersion(existing, second, { archive = "u", sha256 = "f" }), nil)
	test.includes(errorOf(|| -> portfiles.addVersion(existing, second, { archive = "u", sha256 = "0" })), "different archive")
	const wrong = { { "1a" }, { "a b" }, { ("a"):rep(33) }, { 1 }, "x" } ---@type unknown[]
	for _, tags in ipairs(wrong) do test.equal(portfiles.normalizeTags(tags), nil) end
end)

test.it("only owners publish", function()
	const check = require("lde.github.ownership")
	const authority = { top = { pkg = { 7 } }, namespaces = { org = { 8 } } }
	---@param name string
	---@param isNew boolean
	---@param user number?
	---@param isMaintainer boolean?
	local function isAllowed(name, isNew, user, isMaintainer)
		return check(name, isNew, authority, user, isMaintainer == true).isAllowed
	end
	test.truthy(isAllowed("pkg", false, 7))
	test.falsy(isAllowed("pkg", false, 8))
	test.truthy(isAllowed("pkg", false, 8, true))
	test.truthy(isAllowed("org/pkg", false, 8))
	test.truthy(isAllowed("org/new", true, 8))
	test.falsy(isAllowed("org/new", true, 7))
	test.truthy(isAllowed("pkg", false, nil), "GitHub decides later")
	test.includes(check("free/new", true, authority, 7, false).note or "", "not claimed yet")
end)

test.it("opens a pull request from a fork, with a new name for a branch that exists", function()
	sessions.save({ accessToken = "token", login = "me", id = 7 })
	---@param request tests.Request
	---@return table<string, unknown>
	---@return integer
	local function createRef(request)
		if request.body?.ref == "refs/heads/publish/pkg/1.1.0-abababa" then return { message = "Reference already exists" }, 422 end
		return {}, 201
	end
	const fork, sha = "/repos/me/registry", { sha = "s", object = { sha = "base" }, tree = { sha = "t" } }
	answers = {
		["GET " .. REGISTRY] = { default_branch = "main", permissions = { push = false } },
		["POST " .. REGISTRY .. "/forks"] = { full_name = "me/registry" },
		["GET " .. fork .. "/git/ref/heads/main"] = sha, ["GET " .. fork .. "/git/commits/base"] = sha,
		["POST " .. fork .. "/git/blobs"] = sha, ["POST " .. fork .. "/git/trees"] = sha, ["POST " .. fork .. "/git/commits"] = sha,
		["POST " .. fork .. "/git/refs"] = createRef,
		["POST " .. REGISTRY .. "/pulls"] = { html_url = "https://pull" },
	}
	publish.run(config(), { commit = COMMIT, git = "git@github.com:me/pkg.git", branch = "main" }, false)
	const pull = assert(requests[#requests])
	test.includes(pull.body?.head --[[@as string]], "me:publish/pkg/1.1.0-abababa-")
	test.includes(pull.body?.body --[[@as string]], "- Source: `https://github.com/me/pkg.git` (branch `main`)")
	test.includes(pull.body?.body --[[@as string]], "- Author: @me (id 7)")
end)

test.it("a dry run needs no login and changes nothing", function()
	sessions.save({ accessToken = "refused" })
	---@param request tests.Request
	answers["GET " .. REGISTRY] = function(request)
		if request.headers.Authorization then return { message = "Bad credentials" }, 401 end
		return { default_branch = "main" }
	end
	publish.run(config(), { commit = COMMIT, git = "https://x/pkg", branch = "main" }, true)
	for _, request in ipairs(requests) do test.equal(request.method, "GET") end
	test.includes(errorOf(|| -> publish.run(config(), { commit = COMMIT }, false)), "run `lde login` again")
end)

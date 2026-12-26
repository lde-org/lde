--- Publishes a version: a pull request to the registry, which checks and merges it by itself.
const Api = require("lde.github.api")
const auth = require("lde.github.auth")
const checkOwnership = require("lde.github.ownership")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const getConfig = require("lde-core.home.config")
const json = require("lde-core.base.json")
const portfiles = require("lde.github.portfile")
const pullRequests = require("lde.github.pull-request")
const sessions = require("lde.github.session")

--- An address like git@github.com:owner/name as https.
---@param url string
---@return string
local function toHttpsUrl(url)
	const host, path = url:match("^ssh://git@([^/]+)/(.+)$")
	if host then return "https://" .. host .. "/" .. path end
	return (url:gsub("^git@([^:]+):", "https://%1/"))
end

---@param url string
---@return string # "owner/name"
local function getRepository(url)
	const repository = toHttpsUrl(url):gsub("[%s/]+$", ""):gsub("%.git$", ""):match("^https?://github%.com/([^/]+/[^/]+)$")
	if not repository then errors.raise("The registry is not a GitHub repository: " .. url) end
	return repository
end

--- The registry reads this text as well.
---@param config lde.Package.Config
---@param source lde.github.Source
---@param tags string[]?
---@param session lde.github.Session?
---@return string
local function describe(config, source, tags, session)
	const lines = {
		"<!-- lde-publish -->",
		"Publish `" .. config.name .. "@" .. config.version .. "`.",
		"",
		"- Package: `" .. config.name .. "`",
		"- Version: `" .. config.version .. "`",
	}
	if source.archive then
		lines[#lines + 1] = "- Archive: `" .. source.archive .. "`"
	else
		lines[#lines + 1] = "- Commit: `" .. (source.commit or "") .. "`"
		lines[#lines + 1] = "- Source: `" .. (source.git or "") .. "`"
			.. (source.branch and " (branch `" .. source.branch .. "`)" or "")
	end
	if source.sha256 then lines[#lines + 1] = "- SHA-256: `" .. source.sha256 .. "`" end
	const user = session?.login and "@" .. session.login or "unknown"
	lines[#lines + 1] = "- Author: " .. user .. (session?.id and (" (id %d)"):format(session.id) or "")
	if tags then lines[#lines + 1] = "- Tags: " .. table.concat(tags, ", ") end
	return table.concat(lines, "\n") .. "\n"
end

--- A name for a branch. It has a hash in it, as one may have to publish a version again.
---@param config lde.Package.Config
---@param source lde.github.Source
---@return string
local function getBranch(config, source)
	const name, version = config.name:gsub("[^%w%.%-_]+", "-"), config.version:gsub("[^%w%.%-_]+", "-")
	const hash = (source.commit or source.sha256 or "source"):sub(1, 7)
	return "publish/" .. name .. "/" .. version .. "-" .. hash
end

---@param config lde.Package.Config
---@param source lde.github.Source
---@param isDryRun boolean # Only show what would be published. This needs no login.
local function publish(config, source, isDryRun)
	const settings = getConfig()
	const repository = getRepository(settings.registry)
	if source.git then source.git = toHttpsUrl(source.git) end

	local session ---@type lde.github.Session?
	if isDryRun then session = sessions.load() else session = auth.require() end
	const api = Api.new(settings.github?.apiUrl, session, isDryRun)
	const info = api:get("/repos/" .. repository, "read the registry " .. repository)
	const base, permissions = json.asString(info.default_branch) or "master", json.asObject(info.permissions) or {}
	const canPush = permissions.push == true

	const file = "packages/" .. config.name .. ".json"
	const existing = api:readJson(repository, base, file) --[[@as lde.Portfile?]]
	const authority = api:readJson(repository, base, "authority.json") or {}
	const ownership = checkOwnership(config.name, not existing, authority, api.session?.id, canPush or permissions.admin == true)
	if not ownership.isAllowed then errors.raise(ownership.message) end
	console.info(ownership.message)
	if ownership.note then console.info(ownership.note) end

	const portfile = portfiles.addVersion(existing, config, source)
	if not portfile then
		console.info("Version " .. config.version .. " is already published; nothing to do.")
		return
	end
	const title, content = "Publish " .. config.name .. "@" .. config.version, json.encode(portfile)
	if isDryRun then
		console.info("Pull request: " .. title)
		print((content:gsub("\n$", "")))
		return
	end

	local target = repository
	if not canPush then
		target = pullRequests.fork(api, repository, base)
		console.info("Forked the registry as " .. target)
	end
	const url = pullRequests.create(api, target, {
		repository = repository, base = base, branch = getBranch(config, source), title = title,
		body = describe(config, source, portfile.tags, api.session), file = file, content = content,
	})
	console.success("Opened pull request", url)
end

return { run = publish, toHttpsUrl = toHttpsUrl }

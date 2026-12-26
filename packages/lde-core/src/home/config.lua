--- The settings of the user, in the config.json of lde's directory.
const dirs = require("lde-core.home.dirs")
const json = require("lde-core.base.json")

---@class lde.global.Config.GitHub
---@field clientId string? # Of the GitHub app which `lde login` uses.
---@field apiUrl string?

---@class lde.global.Config
---@field registry string # URL
---@field github lde.global.Config.GitHub?

const DEFAULT_REGISTRY = "https://github.com/lde-org/registry"

---@param value unknown
---@return string?
local function asString(value)
	return type(value) == "string" and value or nil
end

local config ---@type lde.global.Config?

--- What is missing or wrong in the file is the default.
---@return lde.global.Config
local function getConfig()
	if config then return config end
	const settings = json.read(dirs.getConfigPath()) or {}
	const github = json.asObject(settings.github)
	const loaded = {
		registry = asString(settings.registry) or DEFAULT_REGISTRY,
		github = github and { clientId = asString(github.clientId), apiUrl = asString(github.apiUrl) } or nil,
	}
	config = loaded
	return loaded
end

return getConfig

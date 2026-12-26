--- Who may publish a package. The registry checks it again, but only after the pull request was made.
const json = require("lde-core.base.json")

---@class lde.github.Ownership
---@field isAllowed boolean
---@field message string
---@field note string?

---@param list unknown
---@param user number
---@return boolean
local function contains(list, user)
	if type(list) ~= "table" then return false end
	for _, entry in pairs(list --[[@as unknown[] ]]) do
		if tonumber(entry) == user then return true end
	end
	return false
end

---@param name string
---@param namespace string?
---@param owners unknown # Of the namespace.
---@param user number?
---@return lde.github.Ownership
local function checkNew(name, namespace, owners, user)
	if namespace and owners and user and not contains(owners, user) then
		return {
			isAllowed = false,
			message = "You do not own the '" .. namespace .. "' namespace; only its owner can publish '" .. name .. "'.",
		}
	end
	return {
		isAllowed = true,
		message = "First publish of " .. name .. ". A moderator must approve this pull request before it goes live.",
		note = namespace and not owners and "Namespace " .. namespace
			.. " is not claimed yet; a moderator will create it when this package is approved." or nil,
	}
end

---@param name string
---@param isNew boolean # The registry does not know it yet.
---@param authority table<string, unknown> # The authority.json of the registry: ids of users by package and namespace.
---@param user number? # Nothing if nobody is logged in.
---@param isMaintainer boolean # Of the registry.
---@return lde.github.Ownership
local function checkOwnership(name, isNew, authority, user, isMaintainer)
	const namespace = name:match("^(.-)/")
	const namespaces, packages = json.asObject(authority.namespaces) or {}, json.asObject(authority.top) or {}
	const owners = namespace and namespaces[namespace]
	if isNew then return checkNew(name, namespace, owners, user) end
	if not user then
		return {
			isAllowed = true,
			message = "Ownership could not be verified without a GitHub login; run `lde login` to check.",
		}
	end
	if contains(packages[name], user) or contains(owners, user) then
		return { isAllowed = true, message = "You own " .. name .. ". This update will be auto-approved and merged." }
	end
	if isMaintainer then
		return { isAllowed = true, message = "Repository maintainer. This update will be auto-approved and merged." }
	end
	return {
		isAllowed = false,
		message = "You do not own " .. name .. "; only its owner or a repository admin can update it.",
	}
end

return checkOwnership

--- Which names a package of the registry may have. The registry checks the same, in schemas/registry.schema.json.
const MAX_LENGTH = 128
const MIN_NAMESPACE_LENGTH = 3
const RULES = "must be lowercase, start with a letter, end with a letter or digit, and contain only a-z, 0-9, _ and -"

---@param part string
---@return boolean
local function isValidPart(part)
	return part:find("^[a-z][a-z0-9_-]*[a-z0-9]$") ~= nil or part:find("^[a-z]$") ~= nil
end

--- What is wrong with a name: `name`, or `namespace/name`.
---@param name string
---@return string? problem
local function checkName(name)
	if name == "" then return "package name cannot be empty" end
	const subject = "package name '" .. name .. "' "
	if #name > MAX_LENGTH then return subject .. "is too long (max " .. MAX_LENGTH .. " characters)" end
	if name:find("^/") or name:find("/$") then return subject .. "is invalid: must not start or end with '/'" end

	const namespace, base = name:match("^([^/]+)/([^/]+)$")
	if not namespace and name:find("/", 1, true) then
		return subject .. "is invalid: a namespace is exactly one level deep (e.g. ns/foo)"
	end
	if not isValidPart(base or name) then return subject .. "is invalid: it " .. RULES end
	if namespace and #namespace < MIN_NAMESPACE_LENGTH then
		return "namespace '" .. namespace .. "' must be at least " .. MIN_NAMESPACE_LENGTH .. " characters"
	end
	if namespace and not isValidPart(namespace) then
		return "namespace '" .. namespace .. "' is invalid: it " .. RULES
	end
	return nil
end

return checkName

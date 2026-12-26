--- What people type for a package: `json`, `json@1.0`, `rocks:lpeg@1.0`, `gh:owner/repo`, or `gh:name@owner/repo`
--- for one package of a monorepo.

---@class lde.PackageName
---@field kind "registry" | "rock" | "git"
---@field name string? # For git, only if it was typed.
---@field version string?
---@field url string? # Of the repository.

const HOSTS = {
	gh = "https://github.com/",
	github = "https://github.com/",
	codeberg = "https://codeberg.org/",
	gitlab = "https://gitlab.com/",
} ---@type table<string, string>

---@param text string
---@return lde.PackageName?
---@return string? err
local function parse(text)
	const prefix, rest = text:match("^(%w+):(.*)$")
	const host = prefix and HOSTS[prefix]
	if host and rest then
		const name, monorepo = rest:match("^([^@]+)@(.+)$")
		const repository = monorepo or rest
		if repository:find("^[^/@]+/[^/@]+$") then return { kind = "git", name = name, url = host .. repository } end
		return nil, ("Invalid git shorthand '%s': expected %s:%sowner/repo"):format(text, prefix, name and "<package>@" or "")
	end

	const rock = text:match("^rocks:(.+)$")
	const full = rock or text
	const name, version = full:match("^([^@]+)@(.*)$")
	return { kind = rock and "rock" or "registry", name = name or full, version = version ~= "" and version or nil }
end

return parse

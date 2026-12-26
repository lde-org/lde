--- The version of a rock is changed in lde.json.
const client = require("lde-core.fetch.rocks")
const edit = require("lde-core.package.edit")

---@param package lde.Package
---@param name string
---@param entry lde.Dependency
---@return boolean isUpdated
---@return string message
return function(package, name, entry)
	if package.rock then return false, "managed by rockspec" end
	const latest, _rockspec, _rock, err = client.resolveBest(entry.name or assert(entry.luarocks), "latest")
	if not latest then return false, err or "not found" end
	const current = entry.version
	if latest == current then return false, "already up to date (" .. latest .. ")" end
	edit.setVersion(package, name, latest)
	return true, (current and current .. " → " or "") .. latest
end

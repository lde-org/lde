const targets = require("sea.targets")

--- The names of what lde can build for, sorted.
---@param isWanted (fun(target: sea.Target): boolean)?
---@return string[]
local function names(isWanted)
	const found = {} ---@type string[]
	for name, target in pairs(targets.all) do
		if not isWanted or isWanted(target) then found[#found + 1] = name end
	end
	table.sort(found)
	return found
end

return names

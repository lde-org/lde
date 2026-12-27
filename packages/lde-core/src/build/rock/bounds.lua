--- A rockspec says where things come from and go to, and could name any file of the user.
const fs = require("fs")
const path = require("path")

const bounds = {}

---@param root string
---@param file string
---@return boolean
function bounds.isInside(root, file)
	const realRoot, real = fs.realpath(root), fs.realpath(file)
	return not real or real == realRoot or realRoot ~= nil and real:sub(1, #realRoot + 1) == realRoot .. path.separator
end

---@param place string # Relative.
---@return boolean
function bounds.isBelow(place)
	return not path.isAbsolute(place) and not place:find("^%a:") and not ("/" .. place:gsub("\\", "/") .. "/"):find("/../", 1, true)
end

--- A rock called "jot.lua" has a directory of this name, and may have the module "jot". That can be in jot/init.lua as well.
---@param root string
---@param place string
---@return string? # nil if it cannot be there, and is only a file with types.
function bounds.getFree(root, place)
	if not fs.isdir(path.join(root, place)) then return place end
	if place:find("%.tl$") then return nil end
	const module = place:match("^(.*)%.lua$")
	return module and path.join(module, "init.lua") or place
end

return bounds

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

return bounds

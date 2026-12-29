const env = require("env")
const fs = require("fs")
const path = require("path")

const manifest = require("lde-core.package.manifest")

--- Help for a command which was run in a directory of a package, and not in the package itself.
---@return string?
local function packageAbove()
	local dir = env.cwd()
	if not dir or fs.exists(manifest.pathIn(dir)) then return nil end
	local place = ".."
	while path.dirname(dir) ~= dir do
		dir = path.dirname(dir)
		if fs.exists(manifest.pathIn(dir)) then return ("There is a package in %s. Go there, or use `lde -C %s`."):format(dir, place) end
		place ..= "/.."
	end
	return nil
end

return packageAbove

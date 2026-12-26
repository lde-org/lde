const fs = require("fs")
const path = require("path")

const Package = require("lde-core.package")

--- Help for a `require` of a package's own module without the name of the package in front.
---@param message string # An error of a program.
---@param packageDir string
---@return string?
local function moduleHint(message, packageDir)
	const missing = message:match("module '([^']+)' not found")
	const looped = message:match("loop or previous error loading module '([^']+)'")
	const required = missing or looped
	const pkg = required and Package.open(packageDir)
	if not required or not pkg or pkg.rock then return nil end

	const name, base = pkg:getName(), required:gsub("%.", path.separator)
	for _, ending in ipairs({ ".lua", ".tl", path.separator .. "init.lua", path.separator .. "init.tl" }) do
		if fs.exists(path.join(pkg:getSrcDir(), base .. ending)) then
			return ('%s is require("%s.%s"): the modules of a package start with its name')
				:format(path.join("src", base .. ending), name, required)
		end
	end
	if looped == name then return ('require("%s") is src/init.lua, which is what runs already'):format(name) end
	return nil
end

return moduleHint

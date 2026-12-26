--- Help for a `require` of a package's own module without the name of the package in front.

const fs = require("fs")
const path = require("path")

const Package = require("lde-core.package")

---@param message string # An error of a program
---@param packageDir string
---@return string?
local function moduleHint(message, packageDir)
	const missing = message:match("module '([^']+)' not found")
	const looped = message:match("loop or previous error loading module '([^']+)'")
	const required = missing or looped
	if not required or not fs.exists(path.join(packageDir, "lde.json")) then return nil end
	const pkg = Package.open(packageDir)
	if not pkg then return nil end
	const name = pkg:getName()

	const file = required:gsub("%.", path.separator)
	for _, candidate in ipairs({ file .. ".lua", file .. ".tl", path.join(file, "init.lua"), path.join(file, "init.tl") }) do
		if fs.exists(path.join(pkg:getSrcDir(), candidate)) then
			return ("%s is require(\"%s.%s\"): the modules of a package start with its name")
				:format(path.join("src", candidate), name, required)
		end
	end
	if looped == name then
		return ("require(\"%s\") is src/init.lua, which is what runs already"):format(name)
	end
	return nil
end

return moduleHint

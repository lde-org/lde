--- What the build of a package depends on: its source, its manifest, its build.lua, and the target.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")

const stamp = require("lde-core.build.stamp")
const toolchain = require("lde-core.native.toolchain")

const inputs = {}

const STAMP_FILE = ".lde-build-stamp"

--- The variables which the script has asked for, with a hash of what they were: one may be a secret.
const VARIABLES_FILE = ".lde-build-env"

---@param value string | false | nil
---@return string
const describe = value -> value and util.hash(value) or "-"

---@param dir string # Where it was built.
---@param variables table<string, string | false>
function inputs.writeVariables(dir, variables)
	const lines = {} ---@type string[]
	for name, value in pairs(variables) do lines[#lines + 1] = name .. " " .. describe(value) .. "\n" end
	table.sort(lines)
	const file = path.join(dir, VARIABLES_FILE)
	if #lines > 0 then fs.write(file, table.concat(lines)) else fs.delete(file) end
end

--- What the variables are now which a build has asked for.
---@param dir string
---@return string? # nil if they are the same as then.
function inputs.findChangedVariables(dir)
	const text = fs.read(path.join(dir, VARIABLES_FILE))
	if not text then return nil end
	const now = text:gsub("(%S+) %S+\n", name -> name .. " " .. describe(env.var(name)) .. "\n")
	return now ~= text and now or nil
end

--- Compares the inputs with those of the last build into a directory.
---@param package lde.Package
---@param dest string
---@return lde.Stamp
function inputs.check(package, dest)
	const names = stamp.listFiles(package:getDir(), "src")
	names[#names + 1] = path.basename(package:getConfigPath())
	names[#names + 1] = path.basename(package:getBuildScriptPath())
	const current = stamp.check(path.join(dest, STAMP_FILE), toolchain.getTargetKey(), package:getDir(), names)
	current.hasChanged = current.hasChanged or inputs.findChangedVariables(dest) ~= nil
	return current
end

return inputs

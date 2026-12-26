--- What the build of a package depends on: its source, its manifest, its build.lua, and the target.
const fs = require("fs")
const path = require("path")
const util = require("util")

const stamp = require("lde-core.build.stamp")
const toolchain = require("lde-core.native.toolchain")

const inputs = {}

const STAMP_FILE = ".lde-build-stamp"

--- Set by lde itself for each build.
const OWN_VARIABLES = { LDE_OUTPUT_DIR = true, LPM_OUTPUT_DIR = true }

--- The variables which a build script reads are inputs as well. Only a hash of their values is kept, as one may be a
--- secret.
---@param package lde.Package
---@return string
function inputs.getKey(package)
	const target = toolchain.getTargetKey()
	const source = fs.read(package:getBuildScriptPath())
	if not source then return target end

	const values = {} ---@type string[]
	for name in source:gmatch("getenv%s*%(?%s*[\"']([%w_]+)[\"']") do
		if not OWN_VARIABLES[name] then
			const value = os.getenv(name) ---@type string?
			values[#values + 1] = value and name .. "=" .. value or name
		end
	end
	if #values == 0 then return target end
	return target .. " env:" .. util.hash(table.concat(values, "\0"))
end

--- Compares the inputs with those of the last build into a directory.
---@param package lde.Package
---@param dest string
---@return lde.Stamp
function inputs.check(package, dest)
	const names = stamp.listFiles(package:getDir(), "src")
	names[#names + 1] = path.basename(package:getConfigPath())
	names[#names + 1] = path.basename(package:getBuildScriptPath())
	return stamp.check(path.join(dest, STAMP_FILE), inputs.getKey(package), package:getDir(), names)
end

return inputs

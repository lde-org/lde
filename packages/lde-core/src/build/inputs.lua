--- What the build of a package depends on: its source, its manifest, its build.lua, the target, and what else its script
--- has used, which is in the `record`.
const fs = require("fs")
const path = require("path")
const util = require("util")

const json = require("lde-core.base.json")
const record = require("lde-core.build.record")
const stamp = require("lde-core.build.stamp")
const toolchain = require("lde-core.native.toolchain")

const STAMP_FILE = ".lde-build-stamp"
const FLAGS_FILE = ".lde-build-features"

--- Is in what was built from a build.lua or from Teal, but not in a rock.
const inputs = { STAMP_FILE = STAMP_FILE }


--- Of lde.json, only what a build can see. All of it is in the hash of an install.
---@param package lde.Package
---@return string
local function describeManifest(package)
	const config = package:readConfig()
	return util.hash(json.encode({
		config.name, config.version or "", config.description or "", config.license or "", config.authors or {},
		json.asOrdered(config.dependencies or {}), json.asOrdered(config.features or {}),
	}))
end

---@class lde.build.Check
---@field hasChanged boolean
---@field isOutdated boolean # Nothing has changed, but `save` makes the next check faster.
---@field save fun()

--- Compares what a build depends on with how it was at the last build into a directory.
---@param package lde.Package
---@param dest string
---@param flags string[]? # The features which are on. Only an install knows them.
---@return lde.build.Check
function inputs.check(package, dest, flags)
	const names = stamp.listFiles(package:getDir(), "src")
	names[#names + 1] = path.basename(package:getBuildScriptPath())
	const own = stamp.check(path.join(dest, STAMP_FILE), toolchain.getTargetKey() .. " " .. describeManifest(package), package:getDir(), names)
	const hasFlags = flags == nil or (fs.read(path.join(dest, FLAGS_FILE)) or "") == table.concat(flags, " ")
	local hasChanged, others = own.hasChanged or not hasFlags, nil ---@type boolean, lde.Stamp?
	if not hasChanged then hasChanged, others = record.check(dest) end
	return {
		hasChanged = hasChanged, isOutdated = own.isOutdated or others ~= nil and others.isOutdated,
		save = function()
			stamp.write(own)
			if flags then
				if #flags > 0 then fs.write(path.join(dest, FLAGS_FILE), table.concat(flags, " ")) else fs.delete(path.join(dest, FLAGS_FILE)) end
			end
			if others then stamp.write(others) end
		end,
	}
end

return inputs

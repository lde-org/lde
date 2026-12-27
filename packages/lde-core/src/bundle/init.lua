--- Makes one Lua file of a package and all that it needs.
const fs = require("fs")
const sea = require("sea")

const build = require("lde-core.build")
const buildTarget = require("lde-core.base.target")
const builder = require("lde-core.native.builder")
const errors = require("lde-core.base.error")
const features = require("lde-core.package.features")
const install = require("lde-core.install")
const modules = require("lde-core.bundle.modules")
const owners = require("lde-core.install.owners")
const nativeext = require("lde-core.native.extensions")
const write = require("lde-core.bundle.text")

const bundle = {}

---@param package lde.Package
---@param platform string?
---@return table<string, string>
local function readNative(package, platform)
	const native = {} ---@type table<string, string>
	for _, file in ipairs(nativeext.scan(package:getModulesDir(), {
		exts = nativeext.extsFor(platform or nativeext.hostPlatform()),
		rootName = package:getName(), isShipped = owners.shippedOf(package),
		excludesFor = features.resolverFor(package),
	})) do
		native[file.cpath] = fs.read(file.path)
	end
	return native
end

--- For a package which is built already.
---@param package lde.Package
---@param isBytecode boolean?
---@param native table<string, string>? # By default those in target/.
---@return string
function bundle.make(package, isBytecode, native)
	return write(modules.getMain(package), modules.collect(package), native or readNative(package), isBytecode == true)
end

--- Builds the package for another machine, and bundles that.
---@param package lde.Package
---@param targetName string
---@param isBytecode boolean?
---@return string
function bundle.makeFor(package, targetName, isBytecode)
	const target, err = sea.getTarget(targetName)
	if not target then errors.raise(err) end
	const isCross = not builder.get():isHostTarget(target)
	buildTarget.set(isCross and target or nil)
	const isDone, result = pcall(function()
		install.dependencies(package)
		build.run(package)
		return bundle.make(package, isBytecode, readNative(package, target.platform))
	end)
	buildTarget.set(nil)
	if not isDone then error(result, 0) end
	return result --[[@as string]]
end

return bundle

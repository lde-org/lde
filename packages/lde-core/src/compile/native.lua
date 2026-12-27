--- The native libraries of a package, for the program that is made of it.
const console = require("lde-core.base.console")
const features = require("lde-core.package.features")
const fs = require("fs")
const nativeext = require("lde-core.native.extensions")
const owners = require("lde-core.install.owners")
const sea = require("sea")
const staticlib = require("lde-core.native.static-library")

---@class lde.compile.Native
---@field link sea.NativeCode # What is linked into the program.
---@field libraries sea.Library[] # What cannot be linked.

const native = {}

---@param package lde.Package
---@param target sea.Target?
---@return lde.nativeext.File[]
local function find(package, target)
	const files = nativeext.scan(package:getModulesDir(), {
		exts = nativeext.extsFor(target and target.platform or nativeext.hostPlatform()),
		rootName = package:getName(), isShipped = owners.shippedOf(package),
		excludesFor = features.resolverFor(package),
	})
	if target?.kind ~= "web" then return files end

	const usable = {} ---@type lde.nativeext.File[]
	for _, file in ipairs(files) do
		if sea.isWasm(fs.read(file.path) or "") then
			usable[#usable + 1] = file
		else
			-- It came with a dependency, or is left from one which is gone. The app may do without it.
			console.warning("Native library '" .. file.name .. "' was not built for the web and is left out")
		end
	end
	return usable
end

--- Linked into the program, a library needs no temporary file.
---@param package lde.Package
---@param target sea.Target?
---@param fallback string? # What happens to one that cannot be linked, for the user.
---@return lde.compile.Native
function native.link(package, target, fallback)
	const collected = staticlib.collect(package, find(package, target))
	for _, library in ipairs(collected.fellBack) do
		console.warning(("Native library '%s' cannot be statically linked (%s); %s"):format(
			library.name, library.reason, fallback or "it is left out"))
	end
	return { link = collected, libraries = collected.shared }
end

--- Everything as it is.
---@param package lde.Package
---@param target sea.Target?
---@return lde.compile.Native
function native.embed(package, target)
	return { link = { objects = {}, libs = {}, artifacts = {} }, libraries = find(package, target) }
end

return native

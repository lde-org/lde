--- Windows opens a console for a program, unless the program says that it has windows of its own.
const errors = require("lde-core.base.error")
const nativeext = require("lde-core.native.extensions")

const subsystem = {}

const SUBSYSTEMS = { console = true, windows = true } ---@type table<unknown, boolean?>

--- Says what is wrong in lde.json before anything is built, also if it is not built for Windows now.
---@param package lde.Package
function subsystem.check(package)
	const wanted = package:readConfig().windows?.subsystem
	if wanted ~= nil and not SUBSYSTEMS[wanted] then
		errors.raise(('The `subsystem` of "windows" in lde.json is "console" or "windows", not "%s"'):format(tostring(wanted)))
	end
end

--- What the linker has to be told.
---@param package lde.Package
---@param target sea.Target?
---@return string? flag # Nothing for other systems, or for what the linker does by itself.
function subsystem.getFlag(package, target)
	const wanted = package:readConfig().windows?.subsystem
	const platform = target and target.platform or nativeext.hostPlatform()
	return wanted and platform == "windows" and "-Wl,--subsystem," .. wanted or nil
end

return subsystem

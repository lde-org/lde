--- The feature flags which the target turns on by itself.
const target = require("lde-core.base.target")

const platform = {}

--- All of them: a manifest may name the flag of another platform.
---@type table<string, true>
platform.NAMES = { windows = true, linux = true, macos = true, ios = true, web = true, bsd = true, unix = true }

---@type table<string, string>
const BY_OS = {
	Windows = "windows", Linux = "linux", OSX = "macos", BSD = "bsd",
	-- As targets have it.
	windows = "windows", linux = "linux", macos = "macos", freebsd = "bsd",
}

---@param os string
---@return string[]
local function flagsOf(os)
	const flag = BY_OS[os]
	if not flag then return {} end
	return flag == "windows" and { flag } or { flag, "unix" }
end

---@param definitions table<string, lde.FeatureDefinition>?
---@return string[]
function platform.flags(definitions)
	const built = target.get()
	if not built then return flagsOf(jit.os) end
	-- iOS is Darwin, but has none of what is only in macOS, like AppKit.
	if built.ios then return { "ios", "unix" } end
	-- A browser has no processes, and its files are in memory.
	if built.kind == "web" then return { "web" } end
	if built.android then
		-- An X11 backend is for Linux and not for Android, but file functions are for both. So a package
		-- that knows only `linux` gets that, and one that knows `android` does not.
		const isLinuxOnly = definitions ~= nil and definitions.linux ~= nil and definitions.android == nil
		return { isLinuxOnly and "linux" or "android", "unix" }
	end
	return flagsOf(built.platform)
end

return platform

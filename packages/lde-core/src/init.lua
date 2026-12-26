--- What other packages use of lde-core. Its own modules do not require this one, but the module they
--- need: that shows what depends on what.
const errors = require("lde-core.error")
const verbosity = require("lde-core.verbosity")

---@class lde.Core
---@field isVerbose boolean
---@field isQuiet boolean
const lde = { error = errors }

-- Never executed: gives the language server real types for the lazy fields below.
if false then
	lde.Lockfile = require("lde-core.lockfile")
	lde.Package = require("lde-core.package")
	lde.runtime = require("lde-core.runtime")
end

-- Loaded on first use: all of them at once took 1.5 ms of every start.
---@type table<string, string>
const lazyModules = {
	Lockfile = "lde-core.lockfile",
	Package = "lde-core.package",
	runtime = "lde-core.runtime",
}

return setmetatable(lde, {
	__index = function(self, name)
		if verbosity[name] ~= nil then return verbosity[name] end
		const moduleName = lazyModules[name]
		if not moduleName then return nil end
		const loaded = require(moduleName)
		rawset(self, name, loaded)
		return loaded
	end,
	__newindex = function(self, name, value)
		if verbosity[name] ~= nil then
			verbosity[name] = value
		else
			rawset(self, name, value)
		end
	end,
})

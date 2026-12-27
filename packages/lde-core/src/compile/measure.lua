--- Says what makes an executable large: all that `lde compile` would put into it.
const fs = require("fs")

const build = require("lde-core.build")
const features = require("lde-core.package.features")
const install = require("lde-core.install")
const modules = require("lde-core.bundle.modules")
const nativeext = require("lde-core.native.extensions")
const owners = require("lde-core.install.owners")

---@class lde.bloat.File
---@field name string # As it is required.
---@field kind "lua" | "native"
---@field bytes integer

---@class lde.bloat.Entry
---@field name string # Of a dependency, as it is in target/.
---@field bytes integer
---@field files lde.bloat.File[] # The largest first.
---@field isRoot boolean # The package itself.

---@class lde.bloat.Report
---@field rootName string
---@field entries lde.bloat.Entry[] # The largest first.
---@field totalBytes integer
---@field luaFiles integer
---@field luaBytes integer
---@field nativeFiles integer
---@field nativeBytes integer

---@param report lde.bloat.Report
---@param file lde.bloat.File
---@param byName table<string, lde.bloat.Entry>
local function add(report, file, byName)
	const name = file.name:match("^[^.]+") or file.name
	local entry = byName[name]
	if not entry then
		entry = { name = name, bytes = 0, files = {}, isRoot = name == report.rootName }
		byName[name] = entry
		report.entries[#report.entries + 1] = entry
	end
	entry.files[#entry.files + 1] = file
	entry.bytes += file.bytes
	report.totalBytes += file.bytes
	if file.kind == "lua" then
		report.luaFiles += 1
		report.luaBytes += file.bytes
	else
		report.nativeFiles += 1
		report.nativeBytes += file.bytes
	end
end

---@param package lde.Package
---@return lde.bloat.Report
local function measure(package)
	install.dependencies(package)
	build.run(package)

	const report = { ---@type lde.bloat.Report
		rootName = package:getName(), entries = {}, totalBytes = 0, luaFiles = 0, luaBytes = 0, nativeFiles = 0, nativeBytes = 0,
	}
	const byName = {} ---@type table<string, lde.bloat.Entry>
	for _, module in ipairs(modules.collect(package)) do
		add(report, { name = module.name, kind = "lua", bytes = #modules.compile(module) }, byName)
	end
	for _, file in ipairs(nativeext.scan(package:getModulesDir(), {
		exts = nativeext.extsFor(nativeext.hostPlatform()),
		rootName = report.rootName, isShipped = owners.shippedOf(package),
		excludesFor = features.resolverFor(package),
	})) do
		const stat = fs.stat(file.path)
		if stat then add(report, { name = file.name, kind = "native", bytes = tonumber(stat.size) or 0 }, byName) end
	end

	table.sort(report.entries, |one, other| -> one.bytes > other.bytes)
	for _, entry in ipairs(report.entries) do table.sort(entry.files, |one, other| -> one.bytes > other.bytes) end
	return report
end

return measure

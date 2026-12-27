--- Finds the Lua modules of a package and of all that is installed for it.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const features = require("lde-core.package.features")
const owners = require("lde-core.install.owners")

---@class lde.bundle.Module
---@field name string # As it is required.
---@field aliases string[] # Other names for it.
---@field source string
---@field file string # What the user knows it as.

---@alias lde.bundle.transform fun(source: string, file: string): string

---@class lde.bundle.Options
---@field features string[]? # Of the package, instead of its defaults.
---@field transform lde.bundle.transform? # Changes the modules of the package itself.

--- A file in target/, before it is clear which names are its own.
---@class lde.bundle.Candidate
---@field names string[] # The best first.
---@field place string
---@field file string
---@field isOwn boolean # A module of the package itself.

const modules = {}

---@param name string
---@return boolean
local function isTest(name) return name:find("%.test%.lua$") ~= nil end

---@param alias string
---@param file string # Below the directory of the package.
---@return string[]
local function getNames(alias, file)
	const dotted = file:gsub("[/\\]", "."):gsub("%.lua$", "")
	const short = dotted:gsub("%.?init$", "")
	if short == dotted then return { alias .. "." .. dotted } end
	-- Some rocks require X/init.lua as "X.init".
	return { short ~= "" and alias .. "." .. short or alias, alias .. "." .. dotted }
end

---@param into { files: lde.bundle.Candidate[], entries: lde.bundle.Candidate[] } # `entries` are the init.lua.
---@param alias string
---@param dir string
---@param excludes string[]?
---@param isOwn boolean
---@param isShipped fun(file: string): boolean
local function addPackage(into, alias, dir, excludes, isOwn, isShipped)
	for file in fs.scan(dir, "**/*.lua") do
		if isTest(file) or features.isExcluded(file, excludes) or not isShipped(path.join(alias, file)) then continue end
		const names = getNames(alias, file)
		const list = #names > 1 and into.entries or into.files
		list[#list + 1] = {
			names = names, place = path.join(dir, file), file = path.join(isOwn and "src" or alias, file), isOwn = isOwn,
		}
	end
end

--- In the order in which Lua would look for them: X.lua comes before X/init.lua.
---@param package lde.Package
---@param requested string[]?
---@return lde.bundle.Candidate[]
local function findCandidates(package, requested)
	const dir, ownName = package:getModulesDir(), package:getName()
	const excludesFor = features.resolverFor(package, requested)
	const isShipped = owners.shippedOf(package)
	const found = {} ---@type lde.bundle.Candidate[]
	const packages = { files = {}, entries = {} } ---@type { files: lde.bundle.Candidate[], entries: lde.bundle.Candidate[] }
	for entry in fs.readdir(dir) or || -> nil do
		const name, place = entry.name, path.join(dir, entry.name)
		-- target/tests is only there for `lde test`. What starts with a dot is lde's own.
		if name:sub(1, 1) == "." or name == "tests" and ownName ~= "tests" then continue end
		if fs.isdir(place) then
			addPackage(packages, name, place, excludesFor(name), name == ownName, isShipped)
		elseif name:find("%.lua$") and not isTest(name) and isShipped(name) then
			const module = name:gsub("%.lua$", "")
			if not features.isExcluded(name, excludesFor(module)) then
				found[#found + 1] = { names = { module }, place = place, file = name, isOwn = false }
			end
		end
	end
	for _, list in ipairs({ packages.files, packages.entries }) do
		for _, candidate in ipairs(list) do found[#found + 1] = candidate end
	end
	return found
end

--- The name of the module that runs.
---@param package lde.Package
---@return string
function modules.getMain(package)
	const bin = package:readConfig().bin or "init.lua"
	return assert(getNames(package:getName(), (bin:gsub("%.tl$", ".lua")))[1])
end

--- Sorted by name, so that the same sources make the same bundle.
---@param package lde.Package
---@param options lde.bundle.Options?
---@return lde.bundle.Module[]
function modules.collect(package, options)
	const found, isTaken = {}, {} ---@type lde.bundle.Module[], table<string, true>
	for _, candidate in ipairs(findCandidates(package, options?.features)) do
		const names = {} ---@type string[]
		for _, name in ipairs(candidate.names) do
			if not isTaken[name] then names[#names + 1] = name end
			isTaken[name] = true
		end
		const name = table.remove(names, 1)
		if not name then continue end
		local source = fs.read(candidate.place)
		if not source then errors.raise("Could not read file: " .. candidate.place) end
		const transform = candidate.isOwn and options?.transform
		if transform then source = transform(source, candidate.place) end
		found[#found + 1] = { name = name, aliases = names, source = source, file = candidate.file }
	end
	table.sort(found, |one, other| -> one.name < other.name)
	return found
end

--- Raises an error if the module is no Lua.
---@param module lde.bundle.Module
---@return string bytecode
function modules.compile(module)
	const chunk, err = loadstring(module.source, module.name)
	if chunk then return string.dump(chunk) end
	const line, message = (err or ""):match("^%[string .-\"%]:(%d+): (.*)$")
	errors.raise("Failed to compile " .. module.file .. (line and ":" .. line or "") .. ": " .. (message or err or "unknown error"))
end

return modules

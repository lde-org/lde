--- A package of LuaRocks: what its rockspec says, in the words of lde.
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")

const backend = require("lde-core.package.rock.backend")
const addDependencies = require("lde-core.package.rock-dependencies")
const applyPlatforms = require("lde-core.package.rock.platforms")
const modules = require("lde-core.package.rock.modules")
const source = require("lde-core.package.rock.source")
const srcRock = require("lde-core.fetch.src-rock")

---@class lde.Rock
---@field dir string
---@field text string # Of the rockspec.
---@field spec rocked.raw.Output
---@field buildType string
---@field files lde.RockFiles
const Rock = {}
Rock.__index = Rock

Rock.findSpec = source.find

---@param dir string
---@return string[]
local function listPrograms(dir)
	const found = {} ---@type string[]
	for entry in fs.isdir(path.join(dir, "bin")) and fs.readdir(path.join(dir, "bin")) or || -> nil do
		if entry.type == "file" then found[#found + 1] = "bin/" .. entry.name end
	end
	return found
end

---@param dir string
---@param rockspec string? # File or URL. By default the one in the directory.
---@param isSrcRock boolean? # Whether the source came with the rockspec.
---@return lde.Rock?
---@return string? err
function Rock.open(dir, rockspec, isSrcRock)
	const text, err = source.read(dir, rockspec)
	if not text then return nil, err end
	const isRead, spec = rocked.parse(text)
	if not isRead or type(spec) ~= "table" then return nil, "Failed to parse rockspec: " .. tostring(spec) end

	applyPlatforms(spec)
	-- "name-1.0/part": the first one is the directory in the archive, and that is `dir` already.
	const part = isSrcRock and (spec.source?.dir or ""):match("^[^/]+/(.+)$")
	if part and fs.isdir(path.join(dir, part)) then dir = path.join(dir, part) end
	const isPrebuilt = isSrcRock and fs.exists(path.join(dir, srcRock.LIST))
	if isPrebuilt then spec.build = { type = "prebuilt", install = { bin = listPrograms(dir) } } --[[@as rocked.raw.Build]] end
	const files = modules.collect(spec.build --[[@as lde.RockBuild?]])
	const rock = setmetatable({ dir = dir, text = text, spec = spec, buildType = spec.build?.type ?? "builtin", files = files }, Rock)
	if rock:isBuiltin() and rock.buildType ~= "none" and not isPrebuilt and next(files.modules) == nil and next(files.nativeModules) == nil then
		modules.detect(files, dir, spec.package or "")
	end
	return rock
end

--- Whether its modules are listed in the rockspec, so that no other build tool is needed.
---@return boolean
function Rock:isBuiltin()
	return self.buildType == "builtin" or self.buildType == "module" or self.buildType == "none" or self.buildType == "prebuilt"
end

--- Whether there is something to compile, or another build tool to run.
---@return boolean
function Rock:needsCompiler()
	return not self:isBuiltin() or next(self.files.nativeModules) ~= nil
end

const MODULE_EXTENSIONS = { lua = true, tl = true, moon = true, so = true, dylib = true, dll = true } ---@type table<string, true>

--- The program which make or cmake installed. A library has only modules there.
---@return string?
function Rock:findInstalledProgram()
	const dir = path.join(self.dir, "target", self.spec.package or "")
	const entries = fs.isdir(dir) and fs.readdir(dir)
	if not entries then return nil end
	for entry in entries do
		const isHidden = entry.name:sub(1, 1) == "."
		if entry.type == "file" and not isHidden and not MODULE_EXTENSIONS[path.extension(entry.name) or ""] then
			return entry.name
		end
	end
	return nil
end

---@return string?
function Rock:findProgram()
	-- If there are several, the one with the name of the rock is meant.
	const names = {} ---@type string[]
	for name, file in pairs(self.files.scripts) do names[#names + 1] = type(name) == "number" ? path.basename(file) : name end
	table.sort(names)
	for _, name in ipairs(names) do
		if name:gsub("%.lua$", "") == self.spec.package then return name end
	end
	if names[1] then return names[1] end
	return not self:isBuiltin() and self:findInstalledProgram() or nil
end

---@return lde.Package.Config
function Rock:readConfig()
	const dependencies = {} ---@type table<string, lde.Dependency>
	addDependencies(dependencies, self.spec.dependencies or {})
	-- Build backends are rocks as well.
	if self.buildType ~= "prebuilt" then
		addDependencies(dependencies, self.spec.build_dependencies or {})
		backend.addTo(dependencies, self.spec)
	end
	return {
		name = self.spec.package or "?",
		version = self.spec.version or "",
		bin = self:findProgram(),
		dependencies = dependencies,
	}
end

return Rock

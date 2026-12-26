--- A package of LuaRocks: what its rockspec says, in the words of lde.
const fs = require("fs")
const path = require("path")
const rocked = require("rocked")

const addDependencies = require("lde-core.package.rock-dependencies")
const modules = require("lde-core.package.rock.modules")
const source = require("lde-core.package.rock.source")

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
---@param rockspec string? # File or URL. By default the one in the directory.
---@return lde.Rock?
---@return string? err
function Rock.open(dir, rockspec)
	const text, err = source.read(dir, rockspec)
	if not text then return nil, err end
	const isRead, spec = rocked.parse(text)
	if not isRead or type(spec) ~= "table" then return nil, "Failed to parse rockspec: " .. tostring(spec) end

	const files = modules.collect(spec.build --[[@as lde.RockBuild?]])
	const rock = setmetatable({ dir = dir, text = text, spec = spec, buildType = spec.build?.type ?? "builtin", files = files }, Rock)
	if rock:isBuiltin() and rock.buildType ~= "none" and next(files.modules) == nil and next(files.nativeModules) == nil then
		modules.detect(files, dir, spec.package or "")
	end
	return rock
end

--- Whether its modules are listed in the rockspec, so that no other build tool is needed.
---@return boolean
function Rock:isBuiltin()
	return self.buildType == "builtin" or self.buildType == "module" or self.buildType == "none"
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
	const name, file = next(self.files.scripts)
	if name and file then return type(name) == "number" ? path.basename(file) : name end
	if self.buildType == "make" or self.buildType == "cmake" then return self:findInstalledProgram() end
	return nil
end

---@return lde.Package.Config
function Rock:readConfig()
	const dependencies = {} ---@type table<string, lde.Dependency>
	addDependencies(dependencies, self.spec.dependencies or {})
	-- Build backends are rocks as well.
	addDependencies(dependencies, self.spec.build_dependencies or {})
	return {
		name = self.spec.package or "?",
		version = self.spec.version or "",
		bin = self:findProgram(),
		dependencies = dependencies,
	}
end

return Rock

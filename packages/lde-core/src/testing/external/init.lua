--- Tests which are not for lde-test: those of a package with a rockspec, or for busted. The `test` section of a rockspec says what runs them, see the backends. They print
--- their results themselves, lde learns only whether they passed.
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")

const addRockspecDependencies = require("lde-core.package.rock-dependencies")
const hasSpecs = require("lde-core.testing.external.specs")
const install = require("lde-core.install")
const interpreter = require("lde-core.testing.external.interpreter")
const verbosity = require("lde-core.base.verbosity")

--- What became of the tests.
---@class lde.testing.External
---@field exitCode integer
---@field command string? # What failed, as it may not even have started.
---@field hasCoverage boolean?
---@field coverageSummary string? # What luacov found.

---@class lde.testing.ExternalRun
---@field package lde.Package
---@field spec rocked.raw.Output
---@field interpreter lde.testing.Interpreter
---@field flags string[] # From the rockspec.
---@field filters string[] # From the command line.
---@field modules { LUA_PATH: string, LUA_CPATH: string } # Environment variables for Lua.
---@field hasCoverage boolean

---@interface lde.testing.Backend
---@field dependencies table<string, lde.Dependency> # What it needs besides the `test_dependencies`.
---@field run fun(run: lde.testing.ExternalRun): lde.testing.External?, string?

const backends = {
	busted = require("lde-core.testing.external.busted"),
	command = require("lde-core.testing.external.command"),
} ---@type table<string, lde.testing.Backend>

--- Any other type is a module `luarocks.test.<type>`, from a rock among the `test_dependencies`.
const custom = require("lde-core.testing.external.custom")

--- What `test.type` says, else what LuaRocks would find. That does not know a `spec/` without a `.busted`, as many have it.
---@param spec rocked.raw.Output
---@param dir string
---@return string?
local function detectType(spec, dir)
	if spec.test?.type then return spec.test.type end
	if fs.exists(path.join(dir, ".busted")) then return "busted" end
	if fs.exists(path.join(dir, "test.lua")) then return "command" end
	if hasSpecs(dir) then return "busted" end
	return nil
end

---@param spec rocked.raw.Output
---@param lua lde.testing.Interpreter
---@return string[]
local function readFlags(spec, lua)
	const platforms = spec.test?.platforms
	const platform = platforms and platforms[ffi.os == "Windows" ? "windows" : "unix"]
	const flags = {} ---@type string[]
	for index, flag in ipairs(platform?.flags or spec.test?.flags or {}) do flags[index] = lua:expand(flag) end
	return flags
end

---@param package lde.Package
---@return { LUA_PATH: string, LUA_CPATH: string }
local function modulePaths(package)
	const dir = package:getModulesDir()
	-- `;;` keeps the default paths, so src/ and spec/ can be reached.
	return {
		LUA_PATH = path.join(dir, "?.lua") .. ";" .. path.join(dir, "?", "init.lua") .. ";;",
		LUA_CPATH = path.join(dir, ffi.os == "Windows" ? "?.dll" : "?.so") .. ";;",
	}
end

---@param external lde.testing.External?
---@param err string?
---@return lde.TestResults
local function toResults(external, err)
	const failures = external and external.exitCode == 0 and 0 or 1
	return { files = {}, total = failures, failures = failures, skipped = 0, external = external, error = err }
end

---@param package lde.Package
---@param filters string[] # Handed to what runs the tests.
---@param hasCoverage boolean # Busted runs with luacov, which prints a report of its own.
---@return lde.TestResults
local function runExternal(package, filters, hasCoverage)
	-- With an lde.json there is no rockspec, and it is here because of its specs.
	const spec = package.rock?.spec or { package = package:getName() } --[[@as rocked.raw.Output]]
	for _, name in ipairs({ "command", "script" }) do
		const value = (spec.test --[[@as table<string, unknown>?]])?.[name]
		if value ~= nil and type(value) ~= "string" then return toResults(nil, "'test." .. name .. "' in the rockspec is not a string") end
	end
	const testType = package.rock and detectType(spec, package:getDir()) or not package.rock and "busted" or nil
	if not testType then
		return toResults(nil, spec.package .. " has no tests: neither `spec/*_spec.lua`, `.busted`, `test.lua` nor a `test` in its rockspec")
	end
	const backend = backends[testType] or custom

	const dependencies = {} ---@type table<string, lde.Dependency>
	for name, dependency in pairs(backend.dependencies) do dependencies[name] = dependency end
	if hasCoverage then dependencies.luacov = { luarocks = "luacov" } end
	addRockspecDependencies(dependencies, spec.test_dependencies or {})
	verbosity.quietly(|| -> install.others(package, dependencies))

	const lua = interpreter.prepare()
	return toResults(backend.run({
		package = package,
		spec = spec,
		interpreter = lua,
		flags = readFlags(spec, lua),
		filters = filters,
		modules = modulePaths(package),
		hasCoverage = hasCoverage,
	}))
end

return runExternal

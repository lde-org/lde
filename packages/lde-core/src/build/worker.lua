--- Runs a build.lua in a process of its own, `lde __build-pkg`, so that several can run at the same time. Both sides
--- are here: `start` for the process that installs, `main` for the worker.
const env = require("env")
const fs = require("fs")
const process = require("process")

const buildTarget = require("lde-core.base.target")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const log = require("lde-core.build.log")
const packages = require("lde-core.package")
const script = require("lde-core.build.script")
const stamp = require("lde-core.build.stamp")
const toolchain = require("lde-core.native.toolchain")
const verbosity = require("lde-core.base.verbosity")

const worker = {}

--- What `lde __build-protocol` prints. To be increased whenever a build.lua has to run in another way.
worker.PROTOCOL = "3"

const isUsable = {} ---@type table<string, boolean>

--- The executable to run, if its worker builds like this code does. The one which runs lde from its source may be
--- older.
---@return string?
function worker.find()
	const executable = os.getenv("LDE_BIN") or env.execPath()
	if not executable then return nil end
	if isUsable[executable] == nil then
		const code, output = process.exec(executable, { "__build-protocol" })
		isUsable[executable] = code == 0 and (output or ""):match("^%s*(%S+)") == worker.PROTOCOL
	end
	return isUsable[executable] and executable or nil
end

---@param code number?
---@param dest string
---@return string
local function describeFailure(code, dest)
	const reason = "build worker exited with code " .. tostring(code)
	const file = log.pathFor(dest)
	-- With --verbose the worker has already shown everything. A log would be of an older build.
	const text = not verbosity.isVerbose and fs.read(file) or nil
	return text and log.describe(reason, file, text) or reason
end

---@param executable string
---@param package lde.Package
---@param dest string
---@param dependencies table<string, string>
---@param modulesDir string
---@param inputs lde.Stamp # Written when it is done.
---@return lde.build.Deferred
function worker.start(executable, package, dest, dependencies, modulesDir, inputs)
	fs.mkdirAll(dest) -- A process cannot start in a directory that does not exist.
	-- The worker opens the package again, so it does not know what the install found out about it.
	const variables = {
		LDE_FEATURES = json.encode(package:getFeatures()),
		LDE_DEPS = json.encode(dependencies),
		LDE_MODULES_DIR = modulesDir,
	}
	if verbosity.isVerbose then variables.LDE_VERBOSE = "1" end
	const child, err = process.spawn(executable, { "__build-pkg", package:getDir(), dest, toolchain.getTargetKey() },
		{ stdout = "inherit", stderr = "inherit", cwd = dest, env = variables })
	if not child then
		errors.raise("Failed to spawn build worker for '" .. package:getName() .. "': " .. (err or "spawn failed"))
	end ---@cast child -nil

	return {
		poll = || -> child:poll() ~= nil or nil,
		finalize = function()
			const code = child:wait()
			if code ~= 0 then return nil, describeFailure(code, dest) end
			stamp.write(inputs)
			return true
		end,
	}
end

--- An object with strings, from a variable that `start` has set.
---@param variable string
---@return table<string, string>
local function readVariable(variable)
	const values = {} ---@type table<string, string>
	for key, value in pairs(json.decode(env.var(variable) or "") or {}) do values[key] = tostring(value) end
	return values
end

---@param packageDir string?
---@param outputDir string?
---@param targetName string?
---@param capture lde.buildLog.Capture?
local function build(packageDir, outputDir, targetName, capture)
	if not packageDir or not outputDir then error("missing package dir or output dir", 0) end
	if targetName and targetName ~= "" then
		const target, targetError = require("sea").getTarget(targetName)
		if not target then error(targetError or "unknown target '" .. targetName .. "'", 0) end
		buildTarget.set(target)
	end

	const package = assert(packages.open(packageDir))
	if env.var("LDE_FEATURES") then
		const features = {} ---@type string[]
		for _, feature in pairs(readVariable("LDE_FEATURES")) do features[#features + 1] = feature end
		package:setFeatures(features)
	end
	const isDone, err = script.run(package, outputDir, readVariable("LDE_DEPS"), assert(env.var("LDE_MODULES_DIR")), capture)
	if not isDone then error(err or "build failed", 0) end
end

--- The worker itself. Whoever started it shows the error.
---@param packageDir string?
---@param outputDir string?
---@param targetName string?
function worker.main(packageDir, outputDir, targetName)
	const capture = not verbosity.isVerbose and log.newCapture() or nil
	const isDone, err = pcall(build, packageDir, outputDir, targetName, capture)
	if isDone then return end
	const message = "__build-pkg: " .. errors.message(err)
	if capture and outputDir then
		capture:append(message .. "\n")
		capture:write(outputDir)
	else
		console.error(message)
	end
	os.exit(1)
end

return worker

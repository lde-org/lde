--- Runs a build.lua in a process of its own, `lde __build-pkg`, so that several can run at the same time. Both sides
--- are here: `start` for the process that installs, `main` for the worker.
const env = require("env")
const fs = require("fs")
const process = require("process")

const buildTarget = require("lde-core.base.target")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const link = require("lde-core.build.link")
const log = require("lde-core.build.log")
const origin = require("lde-core.build.origin")
const packages = require("lde-core.package")
const permission = require("lde-core.build.permission")
const script = require("lde-core.build.script")
const stamp = require("lde-core.build.stamp")
const toolchain = require("lde-core.native.toolchain")
const verbosity = require("lde-core.base.verbosity")

const worker = {}

--- What `lde __build-protocol` prints. To be increased whenever a build.lua has to run in another way.
worker.PROTOCOL = "4"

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

---@param package lde.Package
---@param code number?
---@param dest string
---@return string
local function describeFailure(package, code, dest)
	-- The first is of the script itself, the others of the system, which ends a process by a signal.
	const isStopped = code == nil or code == script.TIMEOUT_CODE or code > 128 and code < 160 or code == 1816
	const reason = isStopped and "it was stopped, as it took too much time or memory" or "build worker exited with code " .. tostring(code)
	const file = log.pathFor(dest)
	-- With --verbose the worker has already shown everything. A log would be of an older build.
	const text = not verbosity.isVerbose and fs.read(file) or nil
	const message = text and log.describe(reason, file, text) or reason
	-- See `guest`. It ran in lde up to 0.11, which gave it all of Lua.
	const isOld = text ~= nil and text:find("a build.lua has no `", 1, true) ~= nil and origin.of(package) ~= nil
	return isOld and message .. "\nThis version was made for an older lde. Try a newer one: lde update " .. package:getName() or message
end

--- How a worker ends that wanted to do something it was not allowed to. Nobody but the process that installs can ask the
--- user.
const FORBIDDEN = { cc = 91, sh = 92 } ---@type table<string, integer>

--- What a worker has to know that is not in the package. In LDE_BUILD, as JSON.
---@class lde.build.Request
---@field features table<string, string>
---@field modulesDir string
---@field dependencies table<string, string>
---@field readable table<string, string>
---@field allowed table<string, string>
---@field isOwn boolean # The user works on this package, and nothing is asked for.

---@param executable string
---@param package lde.Package
---@param dest string
---@param dependencies table<string, string>
---@param modulesDir string
---@param inputs lde.Stamp # Written when it is done.
---@return lde.build.Deferred
function worker.start(executable, package, dest, dependencies, modulesDir, inputs)
	const actions = script.findActions(package)
	permission.require(package, actions)

	---@return process.Child
	local function start()
		link.clear(dest)
		fs.mkdirAll(dest) -- A process cannot start in a directory that does not exist.
		const isOwn = origin.of(package) == nil
		const request = {
			readable = script.getReadable(dependencies, modulesDir, isOwn),
			features = package:getFeatures(), dependencies = dependencies, modulesDir = modulesDir, allowed = actions, isOwn = isOwn,
		}
		const child, err = process.spawn(executable, { "__build-pkg", package:getDir(), dest, toolchain.getTargetKey() }, {
			stdout = "inherit", stderr = "inherit", cwd = dest,
			env = { LDE_BUILD = json.encode(request), LDE_VERBOSE = verbosity.isVerbose and "1" or "" },
		})
		if not child then
			errors.raise("Failed to spawn build worker for '" .. package:getName() .. "': " .. (err or "spawn failed"))
		end ---@cast child -nil
		return child
	end

	local child = start()
	return {
		poll = function()
			const code = child:poll()
			if code == nil then return nil end
			for action, exitCode in pairs(FORBIDDEN) do
				if code == exitCode then
					permission.require(package, { action })
					actions[#actions + 1] = action
					child = start()
					return nil
				end
			end
			return true
		end,
		finalize = function()
			const code = child:wait()
			if code ~= 0 then return nil, describeFailure(package, code, dest) end
			fs.delete(log.pathFor(dest))
			stamp.write(inputs)
			return true
		end,
	}
end

---@param values table<string, string>?
---@return string[]
local function toList(values)
	const list = {} ---@type string[]
	for _, value in pairs(values or {}) do list[#list + 1] = tostring(value) end
	return list
end

---@param packageDir string?
---@param outputDir string?
---@param targetName string?
---@param capture lde.buildLog.Capture?
local function build(packageDir, outputDir, targetName, capture)
	const request = json.decode(env.var("LDE_BUILD") or "") --[[@as lde.build.Request?]]
	if not packageDir or not outputDir or not request then error("missing package dir, output dir or LDE_BUILD", 0) end
	env.set("LDE_BUILD")
	if targetName and targetName ~= "" then
		const target, targetError = require("sea").getTarget(targetName)
		if not target then error(targetError or "unknown target '" .. targetName .. "'", 0) end
		buildTarget.set(target)
	end

	const package = assert(packages.open(packageDir))
	package:setFeatures(toList(request.features))
	const isAllowed = {} ---@type table<string, true>
	for _, action in ipairs(toList(request.allowed)) do isAllowed[action] = true end
	-- It has to exist before this process is locked in, which cannot make files there any more.
	fs.write(log.pathFor(outputDir), "")
	const isDone, err = script.run(package, {
		outDir = outputDir, dependencies = request.dependencies, modulesDir = request.modulesDir,
		readable = toList(request.readable), capture = capture, executable = env.execPath(),
		isAllowed = action -> request.isOwn or isAllowed[action] == true,
		onForbidden = function(action) os.exit(FORBIDDEN[action] or 1) end,
	})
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

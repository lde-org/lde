--- Runs a build.lua in a process of its own, `lde __build-pkg`, so that several can run at the same time. Both sides
--- are here: `start` for the process that installs, `main` for the worker.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")

const buildTarget = require("lde-core.base.target")
const broker = require("lde-core.build.broker")
const channel = require("lde-core.build.channel")
const console = require("lde-core.base.console")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const link = require("lde-core.build.link")
const log = require("lde-core.build.log")
const origin = require("lde-core.build.origin")
const packages = require("lde-core.package")
const script = require("lde-core.build.script")
const toolchain = require("lde-core.native.toolchain")
const sha256 = require("util.sha256")
const verbosity = require("lde-core.base.verbosity")

const worker = {}

--- What `lde __build-protocol` prints. To be increased whenever a build.lua has to run in another way.
worker.PROTOCOL = "7"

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
	const reason = isStopped and "it was stopped, as it took too much time or memory" or code == 1 and "its build.lua failed" or "its build.lua ended with code " .. tostring(code)
	const file = log.pathFor(dest)
	-- With --verbose the worker has already shown everything. A log would be of an older build.
	const text = not verbosity.isVerbose and fs.read(file) or nil
	-- See `guest`. It ran in lde up to 0.11, which gave it all of Lua.
	const missing = text and origin.of(package) and text:match("error: ([^\n]-a build%.lua has no `.*)") or nil
	const forbidden = text and origin.of(package) and text:match("error: ([^\n]-a build%.lua cannot require '.*)") or nil
	const old = missing or forbidden
	if old then
		-- Seldom is it the only one in an old lockfile, and the others would only fail after this one.
		return "it was made for an older lde. If there are newer versions, `lde update` gets them\n  "
			.. old:gsub("%s+$", "") .. "\n  Full build output at " .. file
	end
	return text and log.describe(reason, file, text) or reason
end

--- What a worker has to know that is not in the package. In LDE_BUILD, as JSON.
---@class lde.build.Request
---@field features table<string, string>
---@field modulesDir string
---@field dependencies table<string, string>
---@field readable table<string, string>
---@field objectsDir string?

--- A store for each place that packages come from. In one for all, a package could leave an object which another one takes.
---@param package lde.Package
---@param from lde.build.Origin?
---@return string? # nil if it is not known.
local function getObjectsDir(package, from)
	const id = not from and "own:" .. (fs.realpath(package:getDir()) or package:getDir()) or from?.id
	return id and path.join(dirs.getCacheDir(), "objects", dirs.sanitize(package:getName()) .. "-" .. sha256.sumhexa(id):sub(1, 32)) or nil
end

---@param executable string
---@param package lde.Package
---@param dest string
---@param dependencies table<string, string>
---@param modulesDir string
---@return process.Child
local function spawn(executable, package, dest, dependencies, modulesDir)
	link.clear(dest)
	fs.mkdirAll(dest) -- A process cannot start in a directory that does not exist.
	-- What it is locked in to has to exist by then, also if the compiler is only downloaded when it asks for it.
	for _, dir in ipairs({ path.join(dirs.getUserDir(), "luajit"), dirs.getWasmDir() }) do fs.mkdirAll(dir) end
	const from = origin.of(package)
	const request = {
		objectsDir = getObjectsDir(package, from),
		readable = script.getReadable(dependencies, modulesDir, from == nil),
		features = package:getFeatures(), dependencies = dependencies, modulesDir = modulesDir,
	}
	const child, err = process.spawn(executable, { "__build-pkg", package:getDir(), dest, toolchain.getTargetKey() }, {
		keepsStdin = true, stdout = "pipe", stderr = "inherit", cwd = dest,
		env = { LDE_BUILD = json.encode(request), LDE_VERBOSE = verbosity.isVerbose and "1" or "" },
	})
	if not child then
		errors.raise("Failed to start the build of '" .. package:getName() .. "': " .. (err or "spawn failed"))
	end ---@cast child -nil
	return child
end

---@param executable string
---@param package lde.Package
---@param dest string
---@param dependencies table<string, string>
---@param modulesDir string
---@param finish fun(helper: lde.build.Broker) # Called when it is done.
---@return lde.build.Deferred
function worker.start(executable, package, dest, dependencies, modulesDir, finish)
	const child = spawn(executable, package, dest, dependencies, modulesDir)
	const helper = broker.new(package, true)
	return {
		poll = function()
			const code = child:poll()
			if code ~= nil then return true end
			const need = channel.receive(child)
			if not need then return nil end
			const isAnswered, value = pcall(helper.answer, need)
			if isAnswered then
				channel.reply(child, value --[[@as string?]])
				return nil
			end
			child:kill(true)
			return true
		end,
		finalize = function()
			const code = child:wait()
			const refusal = helper.getRefusal()
			if refusal then return nil, refusal end
			if code ~= 0 then return nil, describeFailure(package, code, dest) end
			fs.delete(log.pathFor(dest))
			finish(helper)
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
	-- It has to exist before this process is locked in, which cannot make files there any more.
	fs.write(log.pathFor(outputDir), "")
	const isDone, err = script.run(package, {
		outDir = outputDir, dependencies = request.dependencies, modulesDir = request.modulesDir,
		readable = request.readable, objectsDir = request.objectsDir, capture = capture, executable = env.execPath(), ask = channel.ask,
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
	const message = errors.message(err)
	if capture and outputDir then
		capture:append("error: " .. message .. "\n")
		capture:write(outputDir)
	else
		console.error(message)
	end
	os.exit(1)
end

return worker

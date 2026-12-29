--- Builds a package into a directory. What that means depends on the package: a link to its source, or what its
--- build.lua, its rockspec or the compiler for Teal make of it. Nothing is done if nothing has changed.
const fs = require("fs")
const path = require("path")
const util = require("util")

const errors = require("lde-core.base.error")
const inputs = require("lde-core.build.inputs")
const link = require("lde-core.build.link")
const lock = require("lde-core.base.lock")
const progress = require("lde-core.base.progress")
const shared = require("lde-core.build.shared")
const record = require("lde-core.build.record")
const teal = require("lde-core.language.teal")
const verbosity = require("lde-core.base.verbosity")

-- Most packages are only linked and need none of these.
const getLog = util.lazy(|| -> require("lde-core.build.log"))
const getRocks = util.lazy(|| -> require("lde-core.build.rock"))
const getScript = util.lazy(|| -> require("lde-core.build.script"))
const getWorker = util.lazy(|| -> require("lde-core.build.worker"))

const WAIT_MILLISECONDS = 5

--- A build which goes on by itself.
---@class lde.build.Deferred
---@field poll fun(): boolean? # True when it has ended, nothing before.
---@field finalize fun(): boolean?, string? # Has to be called then: finishes the build, or says why it failed.

const build = {}

---@param deferred lde.build.Deferred
---@return boolean?
---@return string? err
local function waitFor(deferred)
	const sleep = require("util.system").sleep
	while not deferred.poll() do
		sleep(WAIT_MILLISECONDS)
		progress.tick()
	end
	return deferred.finalize()
end

--- Runs a build here, or lets the caller wait for the compilers it has started.
---@param package lde.Package
---@param dest string
---@param isAsync boolean
---@param run fun(capture: lde.buildLog.Capture?): boolean?, string?, lde.build.Deferred?
---@return lde.build.Deferred?
local function start(package, dest, isAsync, run)
	const name = package:getName()
	const capture = not verbosity.isVerbose and getLog().newCapture() or nil
	-- An install has a line of its own for each package.
	const activity = not isAsync and progress.start(name, { info = "building" }) or nil
	local isDone, err, deferred = run(capture)
	if deferred and isAsync then return deferred end
	if deferred then isDone, err = waitFor(deferred) end
	if activity then activity:finish(isDone and "Built " .. name or nil) end
	if isDone then return nil end

	const reason = "Build script failed for package '" .. name .. "': " .. tostring(err)
	-- A worker has written the log, and it is in the error.
	if deferred or not capture or capture:getText() == "" then errors.raise(reason) end
	errors.raise(getLog().describe(reason, capture:write(dest), capture:getText()))
end

---@param package lde.Package
---@param rock lde.Rock
---@param dest string
---@param isAsync boolean
---@return boolean hasBuilt
---@return lde.build.Deferred?
local function buildRock(package, rock, dest, isAsync)
	const rocks = getRocks()
	const wanted = rocks.getStamp(rock)
	if rocks.isBuilt(dest, wanted) then return false end
	return true, start(package, dest, isAsync, || -> rocks.build(package, rock, dest, wanted))
end

---@param package lde.Package
---@param dest string
---@param current lde.build.Check
---@param isAsync boolean
---@param modulesDir string
---@return lde.build.Deferred?
local function runScript(package, dest, current, isAsync, modulesDir)
	const dependencies = getScript().getDependencyDirs(package, modulesDir)
	const startedAt = os.time()
	---@param helper lde.build.Broker
	local function finish(helper)
		const used = path.join(dest, getScript().USAGE_FILE)
		-- If something has changed while it was used, the next check has to see that.
		if record.write(dest, used, helper.variables, helper.usesCompiler(), helper.files, startedAt) then current.save() end
	end
	const executable = getWorker().find()
	if executable then
		const job = getWorker().start(executable, package, dest, dependencies, modulesDir, finish)
		if isAsync then return job end
		start(package, dest, false, function() return nil, nil, job end)
		return nil
	end

	-- An older lde runs this one from its source, and cannot start a worker of this kind. So nothing is locked in, but
	-- the user is asked all the same.
	const helper = require("lde-core.build.broker").new(package, false)
	start(package, dest, false, function(capture)
		const isDone, err = getScript().run(package, {
			outDir = dest, dependencies = dependencies, modulesDir = modulesDir, readable = {}, capture = capture, ask = helper.answer,
		})
		const refusal = helper.getRefusal()
		return isDone and not refusal, refusal or err
	end)
	finish(helper)
	return nil
end

---@param package lde.Package
---@param dest string
---@param isAsync boolean
---@return boolean hasBuilt
---@return lde.build.Deferred?
local function buildInto(package, dest, isAsync)
	-- It was only a link before.
	if fs.islink(dest) then fs.delete(dest) end
	if package.rock then return buildRock(package, package.rock, dest, isAsync) end

	const current = inputs.check(package, dest, package:getFeatures())
	if not current.hasChanged then
		if current.isOutdated then current.save() end
		return false
	end
	link.clear(dest)
	if package:hasBuildScript() then return true, runScript(package, dest, current, isAsync, path.dirname(dest)) end
	const startedAt = os.time()
	teal.compileDir(package:getSrcDir(), dest)
	if record.write(dest, nil, {}, false, {}, startedAt) then current.save() end
	return false
end

---@param package lde.Package
---@param select fun(): string # See `shared.find`.
---@param dest string
---@param isAsync boolean
---@return boolean hasBuilt
---@return lde.build.Deferred?
local function buildShared(package, select, dest, isAsync)
	-- Its stamp is written last, so a directory with one is complete.
	---@param dir string
	const isBuilt = dir -> fs.isdir(dir) and not inputs.check(package, dir, package:getFeatures()).hasChanged
	const present = select()
	if isBuilt(present) then
		link.update(present, dest)
		return false
	end

	---@param dir string
	const job = shared.build(select, isBuilt, function(dir)
		link.clear(dir)
		return runScript(package, dir, inputs.check(package, dir, package:getFeatures()), isAsync, path.dirname(dest))
	end)
	const finalize = job.finalize
	job.finalize = function()
		const isDone, err = finalize()
		if isDone then link.update(job.getDir(), dest) end
		return isDone, err
	end
	if isAsync then
		job.poll()
		return true, job
	end
	const isDone, err = waitFor(job)
	if not isDone then errors.raise(err or "build failed") end
	return true
end

---@param package lde.Package
---@param destination string? # `target/<name>` of the package by default.
---@param options { async: boolean? }? # `async` returns before compilers and scripts are done.
---@return boolean hasBuilt # If there was something to build, and not only to link.
---@return lde.build.Deferred? deferred # What to wait for. Only with `async`.
function build.run(package, destination, options)
	const dest = destination or package:getTargetDir()
	-- Another process may have removed it from the cache. The lock would make an empty directory of it, which then
	-- looks like a download that is complete.
	if not fs.isdir(package:getDir()) then
		errors.raise("Package source directory disappeared while building '" .. package:getName()
			.. "' (concurrent cache cleanup)")
	end
	if not package:hasBuildScript() and not teal.hasSource(package:getSrcDir()) then
		link.update(package:getSrcDir(), dest)
		return false
	end

	if jit.os == "Windows" then require("lde-core.build.prepare-compiler")(package) end
	const select = shared.find(package, dest)
	if select then return buildShared(package, select, dest, options?.async == true) end

	const held = lock(dest)
	const isDone, hasBuilt, deferred = pcall(buildInto, package, dest, options?.async == true)
	if not isDone or not deferred then held:unlock() end
	if not isDone then error(hasBuilt, 0) end
	if not deferred then return hasBuilt == true end

	const finalize = deferred.finalize
	return true, {
		poll = deferred.poll,
		finalize = function()
			const isFinalized, err = finalize()
			held:unlock()
			return isFinalized, err
		end,
	}
end

--- Whether a package which is built, and not only linked, would be built again. The answer has to be cheap, as each `lde run` asks for
--- all dependencies.
---@param package lde.Package
---@param dest string
---@return boolean
function build.isStale(package, dest)
	if package.rock then return not getRocks().isBuilt(dest, getRocks().getStamp(package.rock)) end
	local current = inputs.check(package, dest)
	if current.hasChanged or not current.isOutdated then return current.hasChanged end
	-- Only times are different, after a checkout for example. The stamp is brought up to date, or each file would be
	-- read again every time.
	const held = lock(dest)
	current = inputs.check(package, dest)
	if not current.hasChanged then current.save() end
	held:unlock()
	return current.hasChanged
end

return build

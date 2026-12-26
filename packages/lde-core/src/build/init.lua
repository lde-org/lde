--- Builds a package into a directory. What that means depends on the package: a link to its source, or what its
--- build.lua, its rockspec or the compiler for Teal make of it. Nothing is done if nothing has changed.
const fs = require("fs")
const lock = require("dirlock")
const path = require("path")
const util = require("util")

const errors = require("lde-core.base.error")
const inputs = require("lde-core.build.inputs")
const link = require("lde-core.build.link")
const progress = require("lde-core.base.progress")
const stamp = require("lde-core.build.stamp")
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
---@field lock dirlock.Lock? # Held until then, so it has to be touched now and then.

const build = {}

--- Windows cannot delete a library which is loaded, but it can rename it. The next build deletes it then.
---@param dir string
local function clearOutput(dir)
	fs.rmdir(dir)
	if not fs.isdir(dir) then return end
	for name in fs.scan(dir, "**") do
		const file = path.join(dir, name)
		if not name:find("%.lde%-old$") then
			const aside = file .. ".lde-old"
			fs.delete(aside)
			fs.move(file, fs.exists(aside) and aside .. "-" .. os.time() or aside)
		end
	end
end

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
	errors.raise(capture and getLog().describe(reason, capture:write(dest), capture:getText()) or reason)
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
	return true, start(package, dest, isAsync, || -> rocks.build(rock, dest, wanted))
end

---@param package lde.Package
---@param dest string
---@param current lde.Stamp
---@param isAsync boolean
---@return lde.build.Deferred?
local function runScript(package, dest, current, isAsync)
	const dependencies = getScript().getDependencyDirs(package, dest)
	const executable = isAsync and getWorker().find()
	if executable then return getWorker().start(executable, package, dest, dependencies, current) end
	start(package, dest, isAsync, capture -> getScript().run(package, dest, dependencies, capture))
	stamp.write(current)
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

	const current = inputs.check(package, dest)
	if not current.hasChanged then
		if current.isOutdated then stamp.write(current) end
		return false
	end
	clearOutput(dest)
	if package:hasBuildScript() then return true, runScript(package, dest, current, isAsync) end
	teal.compileDir(package:getSrcDir(), dest)
	stamp.write(current)
	return false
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

	-- Packages in the cache are built there, by whoever needs them first.
	const held = lock.acquire(dest)
	const isDone, hasBuilt, deferred = pcall(buildInto, package, dest, options?.async == true)
	if not isDone or not deferred then lock.release(held) end
	if not isDone then error(hasBuilt, 0) end
	if not deferred then return hasBuilt == true end

	const finalize = deferred.finalize
	return true, {
		poll = deferred.poll,
		finalize = function()
			const isFinalized, err = finalize()
			lock.release(held)
			return isFinalized, err
		end,
		lock = held,
	}
end

--- Whether a package with a build.lua would be built again. The answer has to be cheap, as each `lde run` asks for
--- all dependencies.
---@param package lde.Package
---@param dest string
---@return boolean
function build.isStale(package, dest)
	local current = inputs.check(package, dest)
	if current.hasChanged or not current.isOutdated then return current.hasChanged end
	-- Only times are different, after a checkout for example. The stamp is brought up to date, or each file would be
	-- read again every time.
	const held = lock.acquire(dest)
	current = inputs.check(package, dest)
	if not current.hasChanged then stamp.write(current) end
	lock.release(held)
	return current.hasChanged
end

return build

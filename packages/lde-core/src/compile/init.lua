--- Makes a program of a package: an executable, a library, or an app for a phone or a browser.
const sea = require("sea")

const build = require("lde-core.build")
const buildTarget = require("lde-core.base.target")
const builder = require("lde-core.native.builder")
const compiler = require("lde-core.native.compiler")
const errors = require("lde-core.base.error")
const install = require("lde-core.install")
const subsystem = require("lde-core.compile.subsystem")
const timings = require("lde-core.base.timings")

---@class lde.compile.Options
---@field isShared boolean? # A library, instead of an executable.
---@field isServed boolean? # A web app for `lde run`, which no browser shall keep.

---@class lde.compile.Job
---@field package lde.Package # It is built already.
---@field target sea.Target? # Nothing for this machine.
---@field isServed boolean

--- What can be made of a package. There is a file for each.
---@interface lde.compile.Kind
---@field label string # For `--timings`.
---@field compile fun(job: lde.compile.Job): string?, string? # Returns the file or directory it has made.

const KINDS = { ---@type table<string, string>
	apk = "android", aab = "android", app = "ios", web = "web",
}

---@param package lde.Package
---@param target sea.Target?
---@param options lde.compile.Options
---@return string
local function produce(package, target, options)
	-- Before the dependencies are built, which takes long.
	subsystem.check(package)
	if target then
		const canBuild, err = builder.get():checkTarget(target)
		if not canBuild then errors.raise(err) end
	else
		compiler.ensure()
	end
	install.dependencies(package)
	const building = timings.start("build " .. package:getName(), "build")
	build.run(package)
	timings.finish(building)

	const name = target and KINDS[target.kind or ""] or options.isShared and "shared" or "executable"
	const kind = require("lde-core.compile.kinds." .. name) --[[@as lde.compile.Kind]]
	const compiling = timings.start(kind.label, "compile")
	const file, err = kind.compile({ package = package, target = target, isServed = options.isServed == true })
	timings.finish(compiling)
	if not file then errors.raise(err, { hint = err and builder.getHint(err) }) end
	return file
end

--- Sea and others raise their errors as text, with a position nobody needs.
---@param err unknown
---@return string | lde.Error
local function cleanError(err)
	if errors.isKnown(err) then return err end
	return (tostring(err):gsub('^%[string "[^"]*"%]:%d+: ', "", 1):gsub("^@?[^%s:]+:%d+: ", "", 1))
end

---@param package lde.Package
---@param targetName string? # One of sea, like "windows-x86-64". By default this machine.
---@param options lde.compile.Options?
---@return string file
local function compile(package, targetName, options)
	local target ---@type sea.Target?
	if targetName then
		const found, err = sea.getTarget(targetName)
		if not found then errors.raise(err) end
		if not builder.get():isHostTarget(found) then target = found end
	end
	-- All builds have to know what they are for.
	buildTarget.set(target)
	const isDone, result = pcall(produce, package, target, options or {})
	buildTarget.set(nil)
	if not isDone then errors.raise(cleanError(result)) end
	return result --[[@as string]]
end

return compile

--- Who may run compilers and commands, and who only says to be somebody who may.
const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const consent = require("lde-core.base.consent")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const origin = require("lde-core.build.origin")
const packages = require("lde-core.package")
const permission = require("lde-core.build.permission")
const provenance = require("lde-core.fetch.provenance")
const registry = require("lde-core.fetch.registry")

env.set("LDE_HOME", path.join(env.tmpdir(), "home"))
consent.isTrustingAll = false
env.set("CI", nil)

const URL = "https://github.com/someone/native"
const versions = { ["1.0.0"] = { commit = ("a"):rep(40) }, ["1.1.0"] = { commit = ("b"):rep(40) } }
registry.syncRegistry = || -> nil
---@param name string
registry.lookupRegistryPackage = name -> name == "native" and { name = "native", git = URL, versions = versions } --[[@as unknown]] --[[@as lde.Portfile]] or nil

local count = 0
---@param name string
---@param source lde.fetch.Provenance?
---@return lde.Package
local function download(name, source)
	count += 1
	const dir = path.join(dirs.getGitCacheDir(), "download-" .. count)
	fs.mkdirAll(path.join(dir, "src"))
	fs.write(path.join(dir, "lde.json"), ('{ "name": "%s", "version": "1.0.0" }'):format(name))
	if source then provenance.note(dir, source) end
	return assert(packages.open(dir))
end

local asked = 0
---@param answer lde.build.Answer?
local function answer(answer)
	consent.getAsker = || -> answer and function()
		asked += 1
		return answer
	end or nil
end

---@param package lde.Package
---@param action lde.build.Action?
---@return boolean
local function isAllowed(package, action) return (pcall(permission.require, package, action or "run", true)) end

test.it("nothing is allowed without an answer, and the message says what to do", function()
	answer(nil)
	const isDone, err = pcall(permission.require, download("native", { git = URL, commit = ("a"):rep(40) }), "run", true)
	test.falsy(isDone)
	test.includes(errors.message(err), "native wants to run programs")
	test.includes(errors.message(err), '"trusted": ["native"]')
end)

test.it("in CI nobody has to answer, if what it runs is locked in", function()
	answer(nil)
	env.set("CI", "true")
	const package = download("native", { git = URL, commit = ("a"):rep(40) })
	const isDone = pcall(permission.require, package, "run", true)
	const isLooseFine = pcall(permission.require, package, "run", false)
	const isSecretFine = pcall(permission.require, package, "env:LDE_TEST_TOKEN", true)
	env.set("CI", "false")
	const isOff = pcall(permission.require, package, "run", true)
	env.set("CI", nil)
	const sandbox = require("lde-core.sandbox")
	test.equal(isDone, sandbox.isSupported() or not sandbox.exists())
	test.falsy(isOff)
	test.falsy(isLooseFine, "nothing locks it in")
	test.falsy(isSecretFine, "a build could send it somewhere")
end)

test.it("in CI a system without any sandbox warns once and goes on, but an old kernel does not", function()
	const sandbox, console = require("lde-core.sandbox"), require("lde-core.base.console")
	const before, warn = { sandbox.isSupported, sandbox.exists }, console.warning
	local exists, warnings = true, 0
	sandbox.isSupported, sandbox.exists = || -> false, || -> exists
	console.warning = function() warnings += 1 end
	answer(nil)
	const package = download("native", { git = URL, commit = ("a"):rep(40) })
	const isAllowed = action -> (pcall(permission.require, package, action, true)) ---@type fun(action: string): boolean
	env.set("CI", "true")
	const isOldKernelFine = isAllowed("run")
	exists = false
	const isFine, isAgainFine, isSecretFine = isAllowed("run"), isAllowed("run"), isAllowed("env:LDE_TEST_TOKEN")
	env.set("CI", nil)
	const isFineOutside = isAllowed("run")
	sandbox.isSupported, sandbox.exists, console.warning = before[1], before[2], warn
	test.falsy(isOldKernelFine)
	test.truthy(isFine and isAgainFine)
	test.equal(warnings, 1)
	test.falsy(isSecretFine)
	test.falsy(isFineOutside, "somebody can answer there")
end)

--- Runs a build.lua which somebody else wrote.
---@param name string
---@param code string
---@return boolean isDone
---@return string target # Where it was built.
---@return string[] asked # In this order.
---@return string err
local function build(name, code)
	const package = download(name, { git = "https://github.com/a/" .. name, commit = ("1"):rep(40) })
	fs.write(package:getBuildScriptPath(), "local build = require('lde-build')\n" .. code)
	const needs = {} ---@type string[]
	const realRequire = permission.require
	---@param from lde.Package
	---@param action lde.build.Action
	---@param isConfined boolean
	---@param what string?
	permission.require = function(from, action, isConfined, what)
		needs[#needs + 1] = action
		return realRequire(from, action, isConfined, what)
	end
	permission.setTrusted({})
	const target = path.join(env.tmpdir(), "built-" .. name)
	const isDone, err = pcall(require("lde-core.build").run, package, target)
	permission.require = realRequire
	return isDone, target, needs, isDone and "" or errors.message(err)
end

test.it("a build is halted when it does something, and goes on from there", function()
	answer("once")
	const isDone, target, needs, err = build("halting", [[
		local counter = build.cacheDir .. "/runs"
		build:write(counter, (build:exists(counter) and build:read(counter) or "") .. "x")
		if false then build:cc({ "never.c" }) end
		build:write("note.txt", "build:cc({}) build:sh 'make'")
		local hidden = "s" .. "h"
		build:write("said.txt", build[hidden](build, "echo hello"))
		build:sh("echo again")
		build:write("runs.txt", build:read(counter))
	]])
	test.truthy(isDone, err)
	test.equal(table.concat(needs, " "), "run", "neither what it only mentions, nor twice")
	test.equal(fs.read(path.join(target, "runs.txt")), "x", "it did not start again")
	test.includes(fs.read(path.join(target, "said.txt")) or "", "hello")
end)

test.it("a script cannot go on after a no", function()
	answer("decline")
	const isDone, target, _, err = build("refused", "pcall(function() build:sh('echo') end) build:write('after.txt', '')")
	test.falsy(isDone)
	test.includes(err, "refused wants to run shell commands, and you declined")
	test.falsy(fs.exists(path.join(target, "after.txt")))
end)

test.it("os.getenv asks for a variable that is set, and there is no other os", function()
	env.set("LDE_TEST_TOKEN", "a secret")
	answer("once")
	const isDone, target, needs, err = build("reading", [[
		local name = "LDE_TEST_" .. "TOKEN"
		build:write("value.txt", os.getenv(name))
		assert(os.getenv("LDE_TEST_UNSET") == nil and os.getenv("PATH") and os.getenv("LDE_OUTPUT_DIR") == build.outDir)
		local isThere, message = pcall(function() return os.execute end)
		assert(not isThere and message:find("build:sh", 1, true))
	]])
	env.set("LDE_TEST_TOKEN")
	test.truthy(isDone, err)
	test.equal(table.concat(needs, " "), "env:LDE_TEST_TOKEN")
	test.equal(fs.read(path.join(target, "value.txt")), "a secret")
end)

test.it("each value of a variable has a build of its own", function()
	answer("once")
	const code = "build:write('init.lua', 'return ' .. (os.getenv('LDE_TEST_' .. 'BACKEND') or 'nil'))"
	const package = download("choosing", { git = "https://github.com/a/choosing", commit = ("1"):rep(40) })
	fs.write(package:getBuildScriptPath(), "local build = require('lde-build')\n" .. code)
	const target = path.join(env.tmpdir(), "choosing")
	const run = require("lde-core.build").run
	const read = || -> fs.read(path.join(target, "init.lua"))
	run(package, target)
	test.equal(read(), "return nil")
	const first = fs.realpath(target)
	env.set("LDE_TEST_BACKEND", "1")
	test.truthy(run(package, target))
	test.equal(read(), "return 1")
	test.notEqual(fs.realpath(target), first)
	test.falsy(run(package, target), "it is there already")
	env.set("LDE_TEST_BACKEND")
	test.falsy(run(package, target), "so is the other one")
	test.equal(fs.realpath(target), first)
end)

test.it("two builds at the same time for other values do not share a directory", function()
	answer("once")
	const package = download("racing", { git = "https://github.com/a/racing", commit = ("1"):rep(40) })
	fs.write(package:getBuildScriptPath(), "local build = require('lde-build') build:write('init.lua', os.getenv('LDE_TEST_MODE'))")
	const run = require("lde-core.build").run
	const jobs, targets = {}, {} ---@type lde.build.Deferred[], string[]
	---@param mode string
	local function with(mode)
		env.set("LDE_TEST_MODE", mode)
		return mode
	end
	for index, mode in ipairs({ "alpha", "beta" }) do
		targets[index] = path.join(env.tmpdir(), "racing-" .. with(mode))
		jobs[index] = select(2, run(package, assert(targets[index]), { async = true }))
	end
	for index, mode in ipairs({ "alpha", "beta" }) do
		with(mode)
		repeat until assert(jobs[index]).poll()
		test.truthy(assert(jobs[index]).finalize())
	end
	env.set("LDE_TEST_MODE")
	for index, mode in ipairs({ "alpha", "beta" }) do test.equal(fs.read(path.join(assert(targets[index]), "init.lua")), mode) end
end)

---@param name string
---@param section string
---@param source lde.fetch.Provenance
---@param declared string? # `source` of the rockspec.
---@return lde.Package
local function downloadRock(name, section, source, declared)
	count += 1
	const dir = path.join(dirs.getGitCacheDir(), "download-" .. count)
	fs.mkdirAll(dir)
	fs.write(path.join(dir, name .. "-1.0-1.rockspec"), ('package = "%s" version = "1.0-1" source = { %s } build = %s'):format(name, declared or 'url = "x"', section))
	provenance.note(dir, source)
	return assert(packages.open(dir))
end

test.it("a rock has to ask as well, unless it is only copied", function()
	const run = require("lde-core.build").run
	const source = { archive = "https://luarocks.org/asking-1.0-1.src.rock" }
	const plain = downloadRock("asking", '{ type = "none" }', source)
	const native = downloadRock("asking", '{ type = "builtin", modules = { asking = "a.c" } }', source)
	fs.write(path.join(native:getDir(), "a.c"), "int luaopen_asking(void *state) { return 0; }")
	const commanded = downloadRock("asking", '{ type = "command", build_command = "echo" }', source)
	const target = path.join(env.tmpdir(), "rocks-asking", "asking")
	permission.setTrusted({})
	answer("decline")
	asked = 0
	run(plain, target)
	test.equal(asked, 0)
	local isDone, err = pcall(run, native, target)
	test.falsy(isDone)
	test.includes(errors.message(err), "asking wants to run the C compiler, and you declined")
	permission.setTrusted({})
	isDone, err = pcall(run, commanded, target)
	test.falsy(isDone)
	test.includes(errors.message(err), "asking wants to run " .. (jit.os == "Windows" and "echo" or "shell commands") .. ", and you declined")
	permission.setTrusted({ "rocks:asking" })
	asked = 0
	run(native, target)
	run(commanded, target)
	test.equal(asked, 0)
end)

test.it("only what luarocks.org has under a name is the rock of this name", function()
	const host, commit = "https://luarocks.org/", ("c"):rep(40)
	const git = "https://github.com/someone/rock.git"
	require("lde-core.fetch.git").rememberCommit(git, "v1", commit)
	const tagged = 'url = "git+https://github.com/someone/rock", tag = "v1"'
	---@param source lde.fetch.Provenance
	---@param declared string?
	---@return string?
	const idOf = function(source, declared) return origin.of(downloadRock("known", '{ type = "none" }', source, declared))?.id end
	test.equal(idOf({ archive = host .. "known-1.0-1.src.rock" }), "rocks:known")
	test.equal(idOf({ archive = "https://x/a.tar.gz", rockspec = host .. "known-1.0-1.rockspec" }, 'url = "https://x/a.tar.gz"'), "rocks:known")
	test.equal(idOf({ git = git, commit = commit, rockspec = host .. "known-1.0-1.rockspec" }, tagged), "rocks:known")
	for _, source in ipairs({
		{ archive = host .. "other-1.0-1.src.rock" }, { archive = "https://evil.org/known-1.0-1.src.rock" },
		{ archive = "https://evil.org/a.tar.gz", rockspec = host .. "known-1.0-1.rockspec" },
		{ git = git, commit = ("d"):rep(40), rockspec = host .. "known-1.0-1.rockspec" },
		{ git = git, commit = commit, rockspec = "https://evil.org/known-1.0-1.rockspec" },
	} --[[@as lde.fetch.Provenance[] ]]) do
		test.notEqual(idOf(source, tagged), "rocks:known")
	end
end)

test.it("once is for this run, and declined is asked again", function()
	const package = download("once", { git = "https://github.com/a/once", commit = ("1"):rep(40) })
	answer("decline")
	asked = 0
	test.falsy(isAllowed(package))
	test.falsy(isAllowed(download("another", { git = "https://github.com/a/another", commit = ("1"):rep(40) })))
	test.equal(asked, 1, "the install has failed already")
	permission.setTrusted({})
	answer("something else" --[[@as unknown]] --[[@as lde.build.Answer]])
	test.falsy(isAllowed(package), "only a clear answer counts")
	permission.setTrusted({})
	answer("once")
	test.truthy(isAllowed(package))
	answer(nil)
	test.truthy(isAllowed(package))
	test.falsy(isAllowed(package, "env:LDE_TEST_TOKEN"), "that is something else")
	test.falsy((fs.read(path.join(dirs.getUserDir(), "approvals.json")) or ""):find("once", 1, true))
end)

test.it("always holds for every version in the registry, and for nobody who only looks like it", function()
	answer("always")
	test.truthy(isAllowed(download("native", { git = URL, commit = ("a"):rep(40) })))
	asked = 0
	answer(nil)
	test.truthy(isAllowed(download("native", { git = URL, commit = ("b"):rep(40) })), "another version")
	test.truthy(isAllowed(download("native", { git = URL .. ".git", commit = ("a"):rep(40) })))
	test.falsy(isAllowed(download("native", { git = URL, commit = ("c"):rep(40) })), "a commit of a fork has the same URL")
	test.falsy(isAllowed(download("native", { git = "https://github.com/evil/native", commit = ("a"):rep(40) })), "only the same name")
	test.falsy(isAllowed(download("other", { git = URL, commit = ("a"):rep(40) })), "only the same source")
	test.falsy(isAllowed(download("native", { archive = URL, sha256 = ("a"):rep(64) })))
	test.falsy(isAllowed(download("native")), "nobody knows where it is from")
	test.equal(asked, 0)
end)

test.it("always holds for exactly one commit or archive of others", function()
	const url = "https://github.com/a/exact"
	answer("always")
	test.truthy(isAllowed(download("exact", { git = url, commit = ("1"):rep(40) })))
	test.truthy(isAllowed(download("packed", { archive = "https://x/a.tar.gz", sha256 = ("1"):rep(64) })))
	answer(nil)
	test.truthy(isAllowed(download("exact", { git = url, commit = ("1"):rep(40) })))
	test.falsy(isAllowed(download("exact", { git = url, commit = ("2"):rep(40) })))
	test.truthy(isAllowed(download("packed", { archive = "https://x/a.tar.gz", sha256 = ("1"):rep(64) })))
	test.falsy(isAllowed(download("packed", { archive = "https://x/a.tar.gz", sha256 = ("2"):rep(64) })))
end)

test.it("the project says whom it trusts, by the name in the registry or by the exact source", function()
	answer(nil)
	permission.setTrusted({ "native", "exact", "git:github.com/a/unknown" })
	test.truthy(isAllowed(download("native", { git = URL, commit = ("b"):rep(40) }), "run"))
	test.falsy(isAllowed(download("native", { git = URL, commit = ("c"):rep(40) }), "run"))
	test.falsy(isAllowed(download("exact", { git = "https://github.com/a/exact", commit = ("3"):rep(40) }), "run"))
	const package = download("exact", { git = "https://github.com/a/exact", commit = ("4"):rep(40) })
	permission.setTrusted({ assert(origin.of(package)?.id) })
	test.truthy(isAllowed(package, "run"))
	permission.setTrusted({})
	test.falsy(isAllowed(package, "run"))
end)

test.it("only the user can read or change the answers", function()
	const file = path.join(dirs.getUserDir(), "approvals.json")
	test.truthy(fs.exists(file))
	if jit.os ~= "Windows" then
		const handle = assert(io.popen("ls -l '" .. file .. "'"))
		test.includes(handle:read("*a") or "", "-rw-------")
		handle:close()
	end
	fs.write(file, '{ "packages": "broken" }')
	test.falsy(isAllowed(download("native", { git = URL, commit = ("a"):rep(40) })))
end)

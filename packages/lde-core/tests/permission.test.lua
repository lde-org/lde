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
local function isAllowed(package, action) return (pcall(permission.require, package, { action or "cc" })) end

test.it("nothing is allowed without an answer, and the message says what to do", function()
	answer(nil)
	const isDone, err = pcall(permission.require, download("native", { git = URL, commit = ("a"):rep(40) }), { "cc", "sh" })
	test.falsy(isDone)
	test.includes(errors.message(err), "native wants to run the C compiler and to run shell commands")
	test.includes(errors.message(err), '"trusted": ["native"]')
end)

test.it("in CI nobody has to answer, if what it runs is locked in", function()
	answer(nil)
	env.set("CI", "true")
	const isDone = isAllowed(download("native", { git = URL, commit = ("a"):rep(40) }), "sh")
	const isSecretFine = isAllowed(download("native", { git = URL, commit = ("a"):rep(40) }), "env:LDE_TEST_TOKEN")
	env.set("CI", "false")
	const isOff = isAllowed(download("native", { git = URL, commit = ("a"):rep(40) }), "sh")
	env.set("CI", nil)
	test.equal(isDone, require("lde-core.sandbox").isSupported())
	test.falsy(isOff)
	test.falsy(isSecretFine, "a build could send it somewhere")
end)

test.it("the text of a build.lua says what to ask for", function()
	const script = require("lde-core.build.script")
	---@param text string
	---@return string
	local function find(text)
		const package = download("scanned")
		fs.write(package:getBuildScriptPath(), text)
		return table.concat(script.findActions(package), " ")
	end
	test.equal(find("build:cc({ '-o' }) build:sh 'make'"), "cc sh")
	test.equal(find("pcall(build.sh, build, 'make')"), "sh")
	test.equal(find("build:lua('generate.lua')"), "sh")
	test.equal(find("build:write('init.lua', build:read('install.sh') .. 'a.cc')"), "")
	env.set("LDE_TEST_TOKEN", "x")
	test.equal(find("build:env('LDE_TEST_TOKEN') build:env('PATH') build:env('LDE_TEST_UNSET')"), "env:LDE_TEST_TOKEN")
	env.set("LDE_TEST_TOKEN")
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
	test.falsy(isAllowed(package, "sh"), "that is something else")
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
	test.truthy(isAllowed(download("native", { git = URL, commit = ("b"):rep(40) }), "sh"))
	test.falsy(isAllowed(download("native", { git = URL, commit = ("c"):rep(40) }), "sh"))
	test.falsy(isAllowed(download("exact", { git = "https://github.com/a/exact", commit = ("3"):rep(40) }), "sh"))
	const package = download("exact", { git = "https://github.com/a/exact", commit = ("4"):rep(40) })
	permission.setTrusted({ assert(origin.of(package)?.id) })
	test.truthy(isAllowed(package, "sh"))
	permission.setTrusted({})
	test.falsy(isAllowed(package, "sh"))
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

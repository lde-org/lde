const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const checkName = require("lde-registry.name")
const Registry = require("lde-registry")

---@param git lde.Registry.Git?
---@return lde.Registry
---@return string dir
local function create(git)
	const dir = path.join(env.tmpdir(), "registry" .. tostring({}):gsub("%W", ""))
	return Registry.new({
		dirFn = || -> dir, url = "https://example.com/registry",
		git = || -> git or error("no network in this test"),
		decodeJson = content -> content == "{}" and { name = "a" } or nil,
		raise = message -> error(message, 0),
	}), dir
end

const portfile = { name = "pkg", git = "https://example.com/pkg", branch = "main", revoked = { "2.0.0" }, versions = {
	["1.0.0"] = "aaa", ["1.2.0"] = { commit = "bbb", git = "https://example.com/other" }, ["2.0.0"] = "ccc",
	["0.9.0"] = { archive = "https://example.com/pkg.tar.gz", sha256 = "ddd" },
} }

test.it("chooses the version that was asked for, never a revoked one", function()
	const registry = create()
	test.equal(registry:resolveVersion(portfile), "1.2.0")
	test.equal(registry:resolveVersion(portfile, "latest"), "1.2.0")
	test.equal(registry:resolveVersion(portfile, "1.0.0"), "1.0.0")
	test.equal(registry:resolveVersion(portfile, "^1.0.0"), "1.2.0")
	for _, wanted in ipairs({ "2.0.0", "1.1.0", "^3.0.0", "^2.0.0" }) do
		test.falsy(pcall(registry.resolveVersion, registry, portfile, wanted), wanted)
	end
end)

test.it("knows where a version comes from", function()
	const registry = create()
	test.deepEqual({ registry:resolveVersion(portfile, "1.0.0") }, { "1.0.0", "aaa", "https://example.com/pkg", "main" })
	test.deepEqual({ registry:resolveVersion(portfile, "1.2.0") }, { "1.2.0", "bbb", "https://example.com/other", "main" })
	const _, commit, git, _branch, archive, sha256 = registry:resolveVersion(portfile, "0.9.0")
	test.equal(commit or git, nil)
	test.equal(archive, "https://example.com/pkg.tar.gz")
	test.equal(sha256, "ddd")
end)

test.it("accepts only names which are safe as a path", function()
	for _, name in ipairs({ "a", "json", "lua-cjson", "org/pkg_2" }) do test.equal(checkName(name), nil, name) end
	for _, name in ipairs({ "", "A", "../etc", "a/../b", "/a", "a/", "org/a/b", "ab/c", "1a", "a-", ("a"):rep(129), "a\0b", "a b" }) do
		test.truthy(checkName(name), "'" .. name .. "' must be refused")
	end
end)

test.it("reads a package of the local copy", function()
	const registry, dir = create()
	fs.mkdirAll(path.join(dir, "packages", "org"))
	fs.write(path.join(dir, "packages", "org", "good.json"), "{}")
	fs.write(path.join(dir, "packages", "bad.json"), "{")
	test.truthy(registry:lookup("org/good"))
	for _, name in ipairs({ "bad", "missing", "../bad" }) do
		const found, err = registry:lookup(name)
		test.equal(found, nil)
		test.truthy(err)
	end
	fs.rmdir(dir)
end)

test.it("makes a copy once, and leaves nothing behind if that fails", function()
	local clones = 0
	const git = {
		---@param dir string
		clone = function(_, dir)
			clones += 1
			fs.mkdirAll(dir)
			if clones == 1 then return nil, "offline" end
			return { updateSubmodules = || -> nil, pull = || -> nil, free = || -> nil }
		end,
		open = || -> nil,
	}
	const failing, failingDir = create(git)
	const isDone, err = pcall(failing.sync, failing)
	test.falsy(isDone)
	test.includes(tostring(err), "offline")
	test.falsy(fs.exists(failingDir))

	const registry, dir = create(git)
	registry:sync()
	registry:sync()
	test.truthy(fs.isdir(dir))
	test.equal(clones, 2)
	fs.rmdir(dir)
end)

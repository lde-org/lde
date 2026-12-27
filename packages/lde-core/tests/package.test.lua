const test = require("lde-test")
const fs = require("fs")
const path = require("path")
const json = require("lde-core.base.json")
const Lockfile = require("lde-core.package.lockfile")
const findPackage = require("lde-core.package.find")
const packages = require("lde-core.package")
const project = require("tests.lib.project")

const COMMIT = ("a"):rep(40)

test.it("reads an lde.json with comments and trailing commas", function()
	const dir = project.write("json5", { ["lde.json"] = [[{
		// the name
		"name": "app",
		"version": "1.0.0",
		"dependencies": { foo: { 'path': "../foo" }, },
	}]] })
	const config = assert(packages.open(dir)):readConfig()
	test.equal(config.name, "app")
	test.equal(config.dependencies?.foo?.path, "../foo")
end)

test.it("says what is wrong with an lde.json", function()
	const cases = {
		["{"] = "Failed to parse",
		['{"version": "1.0.0"}'] = "Missing or invalid 'name'",
		['{"name": "x", "dependencies": {"a": true}}'] = "Invalid entry 'a'",
		['{"name": "x", "dependencies": [1]}'] = "Invalid entry",
	}
	for text, message in pairs(cases) do
		const package, err = packages.open(project.write("broken", { ["lde.json"] = text }))
		test.equal(package, nil)
		test.includes(err or "", message)
	end
	const _, err = packages.open(project.write("empty", { ["file.txt"] = "" }))
	test.includes(err or "", "No package found")
end)

test.it("reads lde.json again after it changed", function()
	const package, dir = project.create("changing")
	test.equal(package:readConfig(), package:readConfig(), "it is not read twice")
	fs.write(path.join(dir, "lde.json"), json.encode({ name = "renamed", version = "0.1.0" }))
	test.equal(package:reloadConfig().name, "renamed")
end)

test.it("a dependency has what the lockfile found, and what only lde.json says", function()
	const package, dir = project.create("pinned", { dependencies = {
		followed = { git = "https://example.com/a", features = { "x" }, package = "a" },
		fixed = { git = "https://example.com/b", commit = COMMIT }, published = { version = "^1.0.0" },
	} })
	const lockfile = Lockfile.new(path.join(dir, "lde.lock"), {
		published = { path = "../published" },
		followed = { git = "https://example.com/a", commit = ("b"):rep(40) },
		fixed = { git = "https://example.com/b", commit = ("c"):rep(40) },
	})
	lockfile:setManifestHash(Lockfile.manifestHash(package:readConfig()))
	test.truthy(lockfile:save())

	const dependencies = package:getDependencies()
	test.match(assert(dependencies.followed), { commit = ("b"):rep(40), name = "a", features = { "x" } })
	test.equal(dependencies.published?.path, nil, "it was a directory once")
	test.equal(dependencies.fixed?.commit, COMMIT, "a commit in lde.json is what the user wants")

	lockfile:setManifestHash("2:of something else")
	lockfile:save()
	test.equal(package:getDependencies().followed?.commit, nil, "an outdated lockfile says nothing")
end)

test.it("a broken lockfile is like none", function()
	const package, dir = project.create("broken-lock")
	for _, text in ipairs({ "{", "[]", '{"version": "1"}' }) do
		fs.write(path.join(dir, "lde.lock"), text)
		test.equal(package:readLockfile(), nil)
	end
end)

test.it("finds a package in a repository with several", function()
	const dir = project.write("monorepo", {
		["lde.json"] = { name = "root", version = "0.1.0" },
		["packages/inner/lde.json"] = { name = "inner", version = "0.1.0" },
	})
	test.equal(assert(findPackage(dir, "root")):getDir(), dir)
	test.equal(assert(findPackage(dir, "inner")):getDir(), path.join(dir, "packages", "inner"))
	const _, err = findPackage(dir, "missing")
	test.includes(err or "", "No package named 'missing'")
end)

test.it("a lockfile of an older lde keeps its versions", function()
	const old = Lockfile.new("lde.lock", { one = { path = "../one" } })
	old:setManifestHash("8a52f1d0")
	test.falsy(old:isStale({ dependencies = { one = { path = "../one" } } }))
	test.truthy(old:isStale({ dependencies = { one = { path = "../one" }, two = { path = "../two" } } }))

	const config = { dependencies = { one = { path = "../one", features = { "x" } }, two = { version = "1" } } }
	old:setManifestHash(Lockfile.manifestHash(config))
	test.falsy(old:isStale({ dependencies = { two = { version = "1" }, one = { features = { "x" }, path = "../one" } } }))
	test.truthy(old:isStale({ dependencies = { one = { path = "../one" }, two = { version = "1" } } }))
end)

test.it("a field of lde.json with a wrong type is named", function()
	const manifest = require("lde-core.package.manifest")
	const cases = {
		{ '"bin": true', "'bin'" }, { '"scripts": { "a": 1 }', "'scripts'" }, { '"trusted": "all"', "'trusted'" },
		{ '"dependencies": { "x": { "path": {} } }', "x.path" }, { '"devDependencies": { "x": { "features": [1] } }', "x.features" },
	} ---@type string[][]
	for _, case in ipairs(cases) do
		const config, err = manifest.decode('{ "name": "a", ' .. assert(case[1]) .. " }", "lde.json")
		test.equal(config, nil)
		test.includes(err or "", assert(case[2]))
	end
	test.truthy(manifest.decode('{ "name": "a", "bin": "a.lua", "authors": ["me"], "features": { "x": ["y"] }, "dependencies": { "x": "1" } }', "lde.json"))
end)

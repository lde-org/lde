const test = require("lde-test")
const fs = require("fs")
const path = require("path")
const cli = require("tests.lib.ldecli")
const project = require("tests.lib.project")
const registry = require("tests.lib.registry")

---@param dir string
---@param args string[]
---@return string output
local function lde(dir, args)
	const result = cli({ "--tree", registry.path(), unpack(args) }, dir)
	test.truthy(result.isDone, table.concat(args, " ") .. ": " .. result.output)
	return result.output
end

---@param dir string
---@param code string
---@return string
local function evaluate(dir, code)
	return cli({ "--tree", registry.path(), "-e", code }, dir).stdout
end

---@param dir string
---@param list string?
---@return table<string, table<string, unknown>>
local function read(dir, list)
	return (project.read(dir)[list or "dependencies"] or {}) --[[@as table<string, table<string, unknown>>]]
end

--- A package in a repository, in several versions.
---@param name string
---@param versions string[]
---@param config {}?
---@return string dir
---@return string[] commits
local function publish(name, versions, config)
	const dir = project.create(name, config)
	const commits, published = {}, {} ---@type string[], table<string, string>
	for index, version in ipairs(versions) do
		fs.write(path.join(dir, "src", "init.lua"), "return '" .. version .. "'")
		commits[index] = registry.commit(dir)
		published[version] = assert(commits[index])
	end
	registry.publish(name, dir, published)
	return dir, commits
end

test.it("adds, updates and removes a package of the registry", function()
	const _, commits = publish("counted", { "1.0.0", "1.1.0", "2.0.0" }, { features = { default = { "hi" }, hi = {} } })
	const dir = project.create("user")
	const show = "require('counted')"

	test.includes(lde(dir, { "add", "counted@1.0.0" }), "+ counted ^1.0.0")
	test.deepEqual(read(dir).counted, { version = "^1.0.0", features = { "hi" } })
	test.equal(evaluate(dir, show), "1.1.0\n")
	test.includes(lde(dir, { "add", "counted@latest" }), "counted ^2.0.0")
	test.equal(evaluate(dir, show), "2.0.0\n")
	test.includes(lde(dir, { "add", "counted" }), "is a dependency already")
	test.falsy(cli({ "--tree", registry.path(), "add", "counted@9.0.0" }, dir).isDone)
	test.equal(read(dir).counted?.version, "^2.0.0", "an error changes nothing")

	lde(dir, { "add", "counted@>=1.0.0 <2.0.0" })
	lde(dir, { "sync" })
	const locked = project.read(dir, "lde.lock").dependencies --[[@as table<string, { commit: string }>]]
	test.equal(locked.counted?.commit, commits[2])
	test.includes(lde(dir, { "outdated" }), "1.1.0 → 2.0.0")

	test.includes(lde(dir, { "remove", "counted" }), "counted")
	test.equal(next(read(dir)), nil)
	test.equal(next(project.read(dir, "lde.lock").dependencies), nil)
	test.includes(lde(dir, { "remove", "counted" }), "is no dependency")
end)

test.it("update moves to the newest version of the range", function()
	const source, commits = publish("ranged", { "1.0.0" })
	const dir = project.create("ranger", { dependencies = { ranged = { version = "^1.0.0" } } })
	lde(dir, { "sync" })
	fs.write(path.join(source, "src", "init.lua"), "return 'new'")
	registry.publish("ranged", source, { ["1.0.0"] = assert(commits[1]), ["1.2.0"] = registry.commit(source) })
	test.equal(evaluate(dir, "require('ranged')"), "1.0.0\n", "the lockfile decides")
	test.includes(lde(dir, { "update", "ranged" }), "ranged")
	test.equal(evaluate(dir, "require('ranged')"), "new\n")
	const output = cli({ "update", "unknown" }, dir).output
	test.includes(output, "Unknown dependency: unknown")
end)

test.it("update moves what a dependency depends on, too", function()
	const source, commits = publish("deep", { "1.0.0" })
	publish("middle", { "1.0.0" }, { dependencies = { deep = { version = "^1.0.0" } } })
	const dir = project.create("top", { dependencies = { middle = { version = "^1.0.0" } } })
	const readCommit = || -> (project.read(dir, "lde.lock").dependencies --[[@as table<string, { commit: string }>]]).deep?.commit
	lde(dir, { "sync" })
	fs.write(path.join(source, "src", "init.lua"), "return 'new'")
	const newest = registry.commit(source)
	registry.publish("deep", source, { ["1.0.0"] = assert(commits[1]), ["1.2.0"] = newest })
	lde(dir, { "update", "middle" })
	lde(dir, { "sync" })
	test.equal(readCommit(), commits[1], "only what was named")
	for _, args in ipairs({ { "update", "deep" }, { "update" } }) do
		const lock = fs.read(path.join(dir, "lde.lock")) or ""
		lde(dir, args)
		lde(dir, { "sync" })
		test.equal(readCommit(), newest)
		fs.write(path.join(dir, "lde.lock"), (lock:gsub(newest, assert(commits[1]))))
	end
end)

test.it("add and update leave a lockfile with everything, and install nothing", function()
	const dir = project.create("pinned")
	const names = || -> project.read(dir, "lde.lock").dependencies --[[@as table<string, unknown>]]
	publish("below", { "1.0.0" })
	const source, commits = publish("above", { "1.0.0" }, { dependencies = { below = { version = "^1.0.0" } } })
	lde(dir, { "add", "above" })
	test.truthy(names().above and names().below, "also what the new one depends on")
	test.falsy(fs.exists(path.join(dir, "target", "above")))
	lde(dir, { "sync", "--locked" })

	publish("besides", { "1.0.0" })
	project.write("above", { ["lde.json"] = { name = "above", version = "1.1.0", dependencies = { besides = { version = "^1.0.0" } } } })
	registry.publish("above", source, { ["1.0.0"] = assert(commits[1]), ["1.1.0"] = registry.commit(source) })
	project.write("pinned", { ["lde.json"] = { name = "pinned", version = "0.1.0", dependencies = { above = { version = "1.0.0" } } } })
	lde(dir, { "sync" })
	test.includes(lde(dir, { "update" }), "1.0.0 → 1.1.0")
	test.truthy(names().above and names().besides)
	lde(dir, { "sync", "--locked" })
	test.truthy(fs.exists(path.join(dir, "target", "besides")))
end)

test.it("adds packages from paths and git, and keeps what is written in lde.json", function()
	const repository = project.create("versioned")
	const commit = registry.commit(repository)
	project.create("local")
	const dir = project.create("careful")
	fs.write(path.join(dir, "lde.json"), '{\n  // mine\n  "name": "careful", "version": "0.1.0",\n  "dependencies": {\n    "local": { "path": "../local" }, // near\n  }\n}\n')

	lde(dir, { "add", "versioned", "--git", repository })
	lde(dir, { "add", "--dev", "helper", "--path", "../local" })
	const text = assert(fs.read(path.join(dir, "lde.json")))
	test.includes(text, "// mine")
	test.includes(text, "// near")
	const locked = project.read(dir, "lde.lock").dependencies --[[@as table<string, { commit: string }>]]
	test.equal(locked.versioned?.commit, commit)
	test.equal(read(dir, "devDependencies").helper?.path, "../local")

	const result = cli({ "add", "versioned@1.0.0" }, dir)
	test.falsy(result.isDone)
	test.includes(result.output, "it is a git dependency")
	test.falsy(cli({ "add", "one", "two", "--path", "../local" }, dir).isDone)
end)

test.it("tree shows what needs what, and why", function()
	project.create("leaf")
	project.create("branch", { dependencies = { leaf = { path = "../leaf" }, root = { path = "../root" } } })
	const dir = project.create("root", { dependencies = {
		branch = { path = "../branch" }, extra = { path = "../leaf", optional = true },
	} })
	const output = lde(dir, { "tree" })
	test.includes(output, "branch")
	test.includes(output, "leaf")
	test.includes(output, "extra")
	test.includes(lde(dir, { "tree", "--why", "leaf" }), "leaf")
	const result = cli({ "tree", "--why", "nothing" }, dir)
	test.falsy(result.isDone)
	test.includes(result.output, "nothing")
end)

test.it("sync installs what is missing, and only then", function()
	project.create("plain")
	const dir = project.create("synced", { dependencies = { plain = { path = "../plain" } }, devDependencies = { tool = { path = "../plain" } } }, {
		["build.lua"] = "print('from the build') require('lde-build'):write('built.lua', 'return 1')",
	})
	---@param name string
	---@return string
	local function place(name) return path.join(dir, "target", name) end
	test.falsy(lde(dir, { "sync", "--production" }):find("from the build", 1, true))
	test.truthy(fs.exists(place("plain")) and fs.exists(place("synced/built.lua")))
	test.falsy(fs.exists(place("tool")))
	test.includes(lde(dir, { "sync" }), "Installed ")
	test.truthy(fs.exists(place("tool")))
	test.includes(lde(dir, { "sync" }), "Up to date")
	fs.delete(place("plain"))
	lde(dir, { "sync" })
	test.truthy(fs.exists(place("plain")))

	fs.write(path.join(dir, "build.lua"), "print('from the build')")
	test.includes(lde(dir, { "sync", "--verbose" }), "from the build")
	lde(dir, { "sync", "--timings" })
	lde(dir, { "sync", "--json" })
	test.includes(assert(fs.read(place("timings.html"))), "</html>")
	test.truthy(project.read(dir, "target/timings.json").units)

	fs.write(path.join(dir, "lde.lock"), "{}")
	project.write("synced", { ["lde.json"] = { name = "synced", version = "0.1.0", dependencies = { gone = { version = "1.0.0" } } } })
	const err = cli({ "--tree", registry.path(), "sync", "--locked" }, dir).output
	test.includes(err, "gone")
end)

test.it("search finds packages by name and description", function()
	publish("searched", { "1.0.0" })
	const output = cli({ "--tree", registry.path(), "search", "about sear" }, nil, { env = { LDE_OFFLINE = "1" } }).output
	test.includes(output, "searched  1.0.0")
end)

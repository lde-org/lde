const test = require("lde-test")
const sea = require("sea")
const target = require("lde-core.base.target")
const features = require("lde-core.package.features")
const parse = require("lde-core.package.features.parse")
const project = require("tests.lib.project")

---@param name string
---@param declared lde.FeatureDeclarations
---@param requested string[]?
---@return string
local function flagsFor(name, declared, requested)
	target.set(assert(sea.getTarget(name)))
	const flags = features.enabledFlags(parse(declared, "app"), requested)
	target.set(nil)
	return table.concat(flags, " ")
end

test.it("the target turns on its own flags", function()
	test.equal(flagsFor("windows-x86-64", {}), "windows")
	test.equal(flagsFor("linux-x86-64", {}), "linux unix")
	test.equal(flagsFor("macos-aarch64", {}), "macos unix")
	test.equal(flagsFor("freebsd-x86-64", {}), "bsd unix")
	test.equal(flagsFor("ios-aarch64-app", { macos = { "appkit" } }), "ios unix", "iOS is no macOS")
	test.equal(flagsFor("web", {}), "web")
	test.equal(flagsFor("android-aarch64-apk", { linux = { "x11" }, android = { "native" } }), "android unix")
	test.equal(flagsFor("android-aarch64-apk", { linux = { "posix" } }), "linux unix", "it knows no Android, but Linux")
end)

test.it("flags which were asked for are on, and turn on dependencies", function()
	const definitions = parse({ fancy = { "chart" }, other = { "unused" } }, "app")
	target.set(assert(sea.getTarget("web")))
	test.deepEqual(features.enabledFlags(definitions, { "fancy", "fancy", "unknown" }), { "fancy", "unknown", "web" })
	test.deepEqual(features.enabledDependencies(definitions, { "fancy" }), { chart = true })
	target.set(nil)
end)

test.it("a module is left out unless a flag that claims it is on", function()
	const definitions = parse({
		one = { "app.raw.first", "app.both" }, two = { "app.raw.second", "app.both" },
	}, "app")
	test.deepEqual(features.excludes(definitions, { "one" }), { "raw/second" })
	test.equal(features.excludes(definitions, { "one", "two" }), nil)
	test.deepEqual(features.excludes(definitions, nil), { "both", "raw/first", "raw/second" })

	const excludes = { "raw/second" }
	for _, file in ipairs({ "raw/second.lua", "raw\\second\\init.lua", "./raw/second.so" }) do
		test.truthy(features.isExcluded(file, excludes), file)
	end
	test.falsy(features.isExcluded("raw/second-other.lua", excludes))
end)

test.it("a mistake in a declaration is an error", function()
	test.falsy(pcall(parse, { flag = "not a list" }, "app"))
	test.falsy(pcall(parse, { default = { "undeclared" } }, "app"))
	test.falsy(pcall(parse, { default = "x" }, "app"))
	const _, defaults = parse({ flag = { "dep" }, default = { "flag", "windows" } }, "app")
	test.deepEqual(defaults, { "flag", "windows" })
end)

test.it("a package by itself has its default flags on", function()
	const package = project.create("defaults", { features = { high = { "defaults.big" }, default = { "high" } } })
	test.truthy(table.concat(package:getFeatures(), " "):find("high", 1, true))
	test.equal(features.resolverFor(package)("defaults"), nil)
	package:setFeatures({ "low" })
	test.deepEqual(package:getFeatures(), { "low" }, "what the install found out counts")
end)

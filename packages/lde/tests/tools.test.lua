const test = require("lde-test")
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const cli = require("tests.lib.ldecli")
const json = require("lde-core.base.json")
const project = require("tests.lib.project")
const registry = require("tests.lib.registry")

---@param dir string?
---@param args string[]
---@return string output
local function lde(dir, args)
	const result = cli({ "--tree", registry.path(), unpack(args) }, dir)
	test.truthy(result.isDone, table.concat(args, " ") .. ": " .. result.output)
	return result.output
end

test.it("makes new projects, which run", function()
	const parent = project.write("projects", { ["file"] = "" })
	const kinds = {
		plain = {}, module = { "--type", "library" }, typed = { "--language", "teal" },
		both = { "--type", "library", "--language", "teal" },
	}
	for name, options in pairs(kinds) do
		lde(parent, { "new", name, unpack(options) })
		const dir = path.join(parent, name)
		test.equal(project.read(dir).name, name)
		test.equal(fs.exists(path.join(dir, "src", "init.tl")), name == "typed" or name == "both")
		lde(dir, { "run" })
	end
	lde(parent, { "new", "folder", "--name", "other-name" })
	test.equal(project.read(path.join(parent, "folder")).name, "other-name")
	for _, args in ipairs({ { "plain" }, { "tests" }, { "x", "--type", "nothing" }, { "missing/x" } }) do
		test.falsy(cli({ "new", unpack(args) }, parent).isDone, table.concat(args, " "))
	end

	const dir = project.write("existing", { ["file"] = "" })
	lde(dir, { "init" })
	test.equal(project.read(dir).name, "existing")
	const result = cli({ "init" }, dir)
	test.falsy(result.isDone)
	test.includes(result.output, "already")
end)

test.it("x runs a program without installing it", function()
	const monorepo = project.write("monorepo", {
		["packages/inner/lde.json"] = { name = "inner", version = "0.1.0" },
		["packages/inner/src/init.lua"] = "print('inner', ...) os.exit(3)",
	})
	-- What is not in lde's own directory may change, so it is not compiled.
	const code, output = process.exec(assert(env.execPath()), { "x", "inner", "--path", monorepo, "a", "b" })
	test.equal((output or ""):gsub("\r", ""), "inner\ta\tb\n")
	test.equal(code, 3)

	const _first, foreign = process.exec(assert(env.execPath()), { "x", "--path", monorepo, "inner", "--help", "-v", "-C", "x", "--path", "y", "--version" })
	test.equal((foreign or ""):gsub("\r", ""), "inner\t--help\t-v\t-C\tx\t--path\ty\t--version\n", "what follows the name is for the program")

	registry.publish("inner", monorepo, { ["0.1.0"] = registry.commit(monorepo) })
	for _ = 1, 2 do
		const _code, stdout = process.exec(assert(env.execPath()), { "--tree", registry.path(), "x", "inner@0.1.0", "c" })
		test.equal((stdout or ""):gsub("\r", ""), "inner\tc\n")
	end
	test.truthy(fs.isdir(path.join(registry.path(), "cache", "x")), "it is compiled and kept")
	const result = cli({ "x", "unknown", "--path", monorepo })
	test.falsy(result.isDone)
	test.includes(result.output, "No package named 'unknown'")
end)

test.it("installs a program and removes it", function()
	const dir = project.create("greeter", {}, { ["src/init.lua"] = "print('hello', ...)" })
	lde(nil, { "install", "--path", dir })
	const wrapper = path.join(registry.path(), "tools", "greeter" .. (jit.os == "Windows" and ".cmd" or ""))
	const _, output = process.exec(wrapper, { "you" }, { unsafe = jit.os == "Windows" })
	test.equal((output or ""):gsub("\r", ""), "hello\tyou\n")
	lde(nil, { "uninstall", "greeter" })
	test.falsy(fs.exists(wrapper))
	test.includes(lde(nil, { "uninstall", "greeter" }), "is not installed")
end)

test.it("compiles and bundles a package, and says how large its parts are", function()
	project.create("part", {}, { ["src/init.lua"] = "return 'part'" })
	const dir = project.create("whole", { dependencies = { part = { path = "../part" } } }, {
		["src/init.lua"] = "print(require('part'), ...)",
	})
	const executable = path.join(dir, "whole" .. (jit.os == "Windows" and ".exe" or ""))
	lde(dir, { "compile", "--outfile", executable })
	const _, output = process.exec(executable, { "x" })
	test.equal((output or ""):gsub("\r", ""), "part\tx\n")

	for _index, options in ipairs({ {}, { "--bytecode" } }) do
		lde(dir, { "bundle", "--outfile", "bundle.lua", unpack(options) })
		const stdout = cli({ "--lua", path.join(dir, "bundle.lua"), "y" }).stdout
		test.equal((stdout or ""):gsub("\r", ""), "part\ty\n")
	end

	test.includes(lde(dir, { "bloat" }), "part")
	const report = cli({ "bloat", "--json", "--binary", executable }, dir).stdout
	const sizes = assert(json.decode(report), report)
	test.greater(sizes.totalBytes --[[@as number]], 0)
	const result = cli({ "compile", "--target", "nothing" }, dir)
	test.falsy(result.isDone)
	test.includes(result.output, "nothing")
end)

const TESTS = { ---@type table<string, string>
	["tests/a.test.lua"] = [[
		local test, name = require("lde-test"), require("tests.lib.name")
		test.it("one", function() print("noise") test.equal(name, "x") test.truthy(io.open("lde.json")) end)
		test.skip("later")
	]],
	["tests/lib/name.lua"] = "return 'x'",
	["src/init.lua"] = "local M = {}\nfunction M.used()\n	return 1\nend\nfunction M.unused()\n	return 2\nend\nreturn M",
}

test.it("tests a package, with coverage", function()
	const files = { ["tests/b.test.lua"] = "require('lde-test').it('two', function() require('tested').used() end)" }
	for name, content in pairs(TESTS) do files[name] = content end
	const dir = project.create("tested", {}, files)
	const output = lde(dir, { "test", "--coverage", "--json", "report.json" })
	test.includes(output, "✓ a.test.lua  1 test  1 skipped")
	test.includes(output, "✓ 2 passed, 1 skipped")
	const report = project.read(dir, "report.json")
	test.equal((report.totalExecutable --[[@as number]]) - (report.totalCovered --[[@as number]]), 1)

	test.includes(lde(dir, { "test", "b" .. ".test.lua" }), "✓ two")
	fs.write(path.join(dir, "tests", "c.test.lua"), "require('lde-test').it('three', function()\n	error('broken')\nend)")
	fs.write(path.join(dir, "tests", "d.test.lua"), "local x = 1")
	const result = cli({ "test" }, dir)
	test.falsy(result.isDone)
	test.includes(result.output, path.join("tests", "c.test.lua:2"))
	test.includes(result.output, "No tests were registered")
	test.includes(result.output, "✗ 2 failed, 2 passed, 1 skipped")
	const none = cli({ "test", "nothing" }, dir).output
	test.includes(none, "No test files match")
end)

test.it("tests all packages of a directory, but none which are data of a test", function()
	const root = project.write("many", { ["file"] = "" })
	for _, name in ipairs({ "first", "second" }) do
		project.create("many/" .. name, { name = name }, TESTS)
	end
	project.create("many/first/tests/data", { name = "data" }, { ["tests/bad.test.lua"] = "require('lde-test').it('data', function() end)" })
	project.create("many/untested", { name = "untested" })
	for _, jobs in ipairs({ "1", "4" }) do
		const output = lde(root, { "test", "--jobs", jobs })
		test.includes(output, "✓ 3 passed, 2 skipped in 2 packages")
	end
	for _, jobs in ipairs({ "0", "-1", "1.5", "many" }) do
		const refused = cli({ "test", "--jobs=" .. jobs }, root)
		test.falsy(refused.isDone)
		test.includes(refused.output, "--jobs takes a whole number from 1 on")
	end
	const result = cli({ "test" }, project.write("nothing", { ["file"] = "" }))
	test.falsy(result.isDone)
	test.includes(result.output, "No packages with tests found")
end)

test.it("never tests more files at once than --jobs says, over all packages", function()
	const root = project.write("crowd", { ["running/file"] = "", ["seen/file"] = "" })
	-- Each file says that it runs, waits, and counts who else does.
	const code = [[
		local root, own, names = %q, %q, { "a1", "a2", "a3", "a4", "b1", "b2", "b3", "b4" }
		require("lde-test").it("counts", function()
			io.open(root .. "/running/" .. own, "w"):close()
			local count, deadline = 0, os.clock() + 0.15
			while os.clock() < deadline do end
			for _, name in ipairs(names) do
				local file = io.open(root .. "/running/" .. name)
				if file then file:close() count = count + 1 end
			end
			os.remove(root .. "/running/" .. own)
			local file = io.open(root .. "/seen/" .. own, "w")
			file:write(count)
			file:close()
		end)
	]]
	for _, name in ipairs({ "a", "b" }) do
		const files = {} ---@type table<string, string>
		for index = 1, 4 do
			files["tests/" .. index .. ".test.lua"] = code:format((root:gsub("\\", "/")), name .. index)
		end
		project.create("crowd/" .. name, { name = name }, files)
	end
	test.includes(lde(root, { "test", "--jobs", "3" }), "8 passed")
	local most = 0
	for _, name in ipairs({ "a", "b" }) do
		for index = 1, 4 do most = math.max(most, tonumber(fs.read(path.join(root, "seen", name .. index))) or 0) end
	end
	test.truthy(most <= 3, "there were " .. most .. " at once")
	test.truthy(most >= 2, "they run in parallel")
end)

test.it("syncs all packages of a directory, also if one of them fails", function()
	const root = project.write("fleet", { ["file"] = "" })
	project.create("fleet/base", { name = "base" })
	project.create("fleet/deep/user", { name = "user", dependencies = { base = { path = "../../base" } } })
	project.create("fleet/base/tests/data", { name = "data", dependencies = { none = { path = "../none" } } })
	const output = lde(root, { "sync" })
	test.includes(output, "base: ")
	test.includes(output, "user: installed 1 package")
	test.falsy(output:find("data", 1, true))
	test.truthy(fs.exists(path.join(root, "deep", "user", "target", "base")))

	project.create("fleet/broken", { name = "broken", dependencies = { none = { path = "../none" } } })
	const result = cli({ "sync" }, root)
	test.falsy(result.isDone)
	test.includes(result.output, "user: up to date")
	test.includes(result.output, "Failed to sync 1 of 3 packages: broken")
end)

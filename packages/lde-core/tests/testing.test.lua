const test = require("lde-test")
const findCodeLines = require("lde-core.testing.code-lines")
const install = require("lde-core.install")
const runTests = require("lde-core.testing")
const packages = require("lde-core.package")
const project = require("tests.lib.project")

test.it("finds the lines with code", function()
	const lines = findCodeLines(table.concat({
		"#!/usr/bin/env lde", -- 1
		"-- a comment", -- 2
		"local text = [[", -- 3
		"text", -- 4
		"]]", -- 5
		"local function inner()", -- 6
		"	return text", -- 7
		"end", -- 8
		"return inner", -- 9
	}, "\n"))
	const isCode = {} ---@type table<integer, true>
	for _, line in ipairs(lines) do isCode[line] = true end
	for line, expected in pairs({ [2] = false, [4] = false, [7] = true, [9] = true }) do
		test.equal(isCode[line] == true, expected, "line " .. line)
	end
	test.deepEqual(findCodeLines("not Lua"), {})
end)

---@param name string
---@return lde.TestResults
local function run(name)
	const package = project.create(name, {}, {
		["src/init.lua"] = "local m = {}\nfunction m.a()\n	return 1\nend\nfunction m.b()\n	return 2\nend\nfunction m.c()\n	return 3\nend\nreturn m\n",
		["src/unused.lua"] = "return 1\n",
		["tests/a.test.lua"] = "local t = require('lde-test') t.it('a', function() t.equal(require('" .. name .. "').b(), 2) end)",
		["tests/b.test.lua"] = "local t = require('lde-test') t.it('b', function() t.equal(require('" .. name .. "').c(), 4) end) t.skip('c')",
		["tests/broken.test.lua"] = "local = 1",
		["tests/data/not-a-test.lua"] = "error('must not run')",
	})
	install.dependencies(package)
	return runTests(package, nil, {}, { hasCoverage = true })
end

test.it("counts what passed, failed and was skipped, and the lines which ran", function()
	const results = run("counted")
	test.equal(results.total, 3)
	test.equal(results.failures, 2)
	test.equal(results.skipped, 1)
	test.equal(#results.files, 3)

	const files = assert(results.coverage):compute()
	test.equal(#files, 2)
	for _, file in ipairs(files) do
		if file.file:find("unused.lua", 1, true) then
			test.equal(file.covered, 0, "a file which no test loads counts as well")
		else
			test.equal(file.executable - file.covered, 1, "only a() never ran, the others did in two files")
		end
	end
end)

---@param name string
---@param section string # `test` of the rockspec.
---@param files table<string, string>
---@return lde.TestResults
local function runRock(name, section, files)
	const all = { [name .. "-1.0-1.rockspec"] = ([[
		rockspec_format = "3.0"
		package = "%s"
		version = "1.0-1"
		source = { url = "x.git" }
		dependencies = {}
		build = { type = "none" }
		%s
	]]):format(name, section) } ---@type table<string, string | {}>
	for file, content in pairs(files) do all[file] = content end
	return runTests(assert(packages.open(project.write(name, all))), nil, {})
end

test.it("the exit code of the test command of a rock counts", function()
	const passed = runRock("rock-ok", [[test = { type = "command", command = "exit 0" }]], {})
	test.equal(passed.external?.exitCode, 0)
	test.equal(passed.failures, 0)
	const failed = runRock("rock-bad", [[test = { type = "command", command = "exit 3" }]], {})
	test.equal(failed.external?.exitCode, 3)
	test.equal(failed.failures, 1)
end)

test.it("test.lua of a rock runs without being named", function()
	test.equal(runRock("rock-file", "", { ["test.lua"] = "assert(io.open('test.lua'))" }).failures, 0)
	test.equal(runRock("rock-file-bad", "", { ["test.lua"] = "error('no')" }).failures, 1)
	test.includes(runRock("rock-table", [[test = { type = "command", command = {} }]], {}).error or "", "'test.command' in the rockspec is not a string")
	test.includes(runRock("rock-none", "", {}).error or "", "rock-none has no tests")
	test.includes(runRock("rock-missing", [[test = { type = "command", script = "gone.lua" }]], {}).error or "", "does not exist")
end)

test.it("what one file sets in the environment is not there for the next, also with one job", function()
	const code = "local t = require('lde-test') t.it('is alone', function() local env = require('env') t.equal(env.var('LDE_TEST_LEFT'), nil) env.set('LDE_TEST_LEFT', '1') end)"
	const package = project.create("alone", {}, { ["tests/a.test.lua"] = code, ["tests/b.test.lua"] = code })
	install.dependencies(package)
	const results = runTests(package, nil, {}, { jobs = 1 })
	test.equal(results.total, 2)
	test.equal(results.failures, 0)
end)

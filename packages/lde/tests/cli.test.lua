const test = require("lde-test")
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const list = require("lde.cli.list")
const cli = require("tests.lib.ldecli")
const project = require("tests.lib.project")
const version = require("lde-core.base.version")

---@param args string[]
---@param dir string?
---@return string output
local function succeed(args, dir)
	const result = cli(args, dir)
	test.truthy(result.isDone, result.output)
	return result.output
end

--- It is told what is wrong, and not that lde has crashed.
---@param args string[]
---@param message string
---@param dir string?
local function fail(args, message, dir)
	const result = cli(args, dir)
	test.falsy(result.isDone, table.concat(args, " "))
	test.includes(result.stderr, message)
	test.falsy(result.stderr:find("crashed", 1, true), result.stderr)
end

const EMPTY = project.write("empty", { ["file.txt"] = "" })

test.it("every command has help, which `lde help` lists", function()
	const overview = succeed({ "help" })
	test.equal(succeed({}), overview)
	test.equal(succeed({ "--help" }), overview)
	for _, name in ipairs(list.names()) do
		const command = list.get(name)
		test.equal(command.name, name)
	end
	for _, group in ipairs(list.groups) do
		for _, command in ipairs(group.commands) do test.includes(overview, command.summary) end
	end
	const help = succeed({ "add", "--help" })
	test.includes(help, "lde add <name>")
	test.includes(help, "--branch")
	test.equal(succeed({ "help", "add" }), help)
	test.includes(succeed({ "help", "i" }), "lde install")
	test.includes(succeed({ "help", "options" }), "-C, --cwd <dir>")
	test.includes(succeed({ "compile", "--target", "list" }), "windows-x86-64\n")
end)

test.it("shows the version", function()
	for _, args in ipairs({ { "--version" }, { "-v" }, { "-C", EMPTY, "--version" } }) do
		test.includes(succeed(args), version)
	end
end)

test.it("says what is wrong", function()
	fail({ "compil" }, "Did you mean", EMPTY)
	fail({ "frobnicate" }, "Unknown command 'frobnicate'", EMPTY)
	fail({ "help", "frobnicate" }, "Unknown command", EMPTY)
	fail({ "./missing.lua" }, "No file at path './missing.lua'", EMPTY)
	fail({ "completion", "tcsh" }, "tcsh", EMPTY)
	fail({ "-C", "missing", "tree" }, "Directory does not exist", EMPTY)
	for _, command in ipairs({ "run", "sync", "tree", "update", "outdated", "compile", "bundle", "bloat", "publish" }) do
		fail({ command }, "No package found", EMPTY)
	end
	for _, command in ipairs({ "add", "remove", "uninstall", "x", "search", "new" }) do fail({ command }, "Usage: lde " .. command, EMPTY) end
	fail({ "x", "gh:owner/repo@1.0.0" }, "Invalid git shorthand", EMPTY)
end)

test.it("completes commands, scripts, options and files", function()
	const dir = project.create("completing", { scripts = { deploy = "echo" } }, { ["data/notes.txt"] = "" })
	---@param words string[]
	---@param expected string[]
	local function complete(words, expected)
		const output = cli({ "__complete", unpack(words) }, dir).output
		test.equal(output, #expected > 0 and table.concat(expected, "\n") .. "\n" or "")
	end
	complete({ "un" }, { "uninstall" })
	complete({ "dep" }, { "deploy" })
	complete({ "help", "comp" }, { "compile", "completion" })
	complete({ "sync", "--lo" }, { "--locked" })
	complete({ "run", "data/n" }, {})
	complete({ "run", "--target", "" }, { "web" })
	complete({ "run", "--", "de" }, {})
	for _, shell in ipairs({ "bash", "zsh", "fish" }) do test.includes(succeed({ "completion", shell }), "lde") end
end)

test.it("runs code and prints what it returns", function()
	project.create("tool", {}, { ["src/init.lua"] = "return { word = 'found' }" })
	const dir = project.create("evaluating", { dependencies = { tool = { path = "../tool" } } })
	test.equal(succeed({ "-e", "1 + 1" }, EMPTY), "2\n")
	test.equal(cli({ "-e", "require('tool').word" }, dir).stdout, "found\n")
	fail({ "-e", "error('broken')" }, "broken", EMPTY)
end)

test.it("--lua is the program lua", function()
	project.write("interpreted", { ["show.lua"] = "print(value, arg[0], ...)" })
	const dir = project.write("interpreted", {})
	test.equal(succeed({ "--lua", "-v" }, dir), jit.version .. "\n")
	test.equal(succeed({ "--lua", "-lstring", "-eprint(1)", "-l", "table", "-e", "print(2)" }, dir), "1\n2\n")
	test.includes(cli({ "--lua", "-x" }, dir).output, "no option -x")
	-- As a program called `lua`, which has no options of lde.
	const program = path.join(dir, jit.os == "Windows" and "lua.exe" or "lua")
	fs.copy(assert(env.execPath()), program)
	if jit.os ~= "Windows" then fs.chmod(program, 0x1ed) end
	const _, own = process.exec(program, { "-e", "io.write(arg[-3] ~= nil and 'found' or 'none', ' ', 7)" })
	test.equal(own, "found 7")
	test.equal(succeed({ "--lua", "-e", "value = 1", "show.lua", "--version", "b" }, dir), "1\tshow.lua\t--version\tb\n")
	project.write("interpreted", { ["before.lua"] = "local first = 0 while arg[first - 1] do first = first - 1 end print(first, arg[first], arg[-1])" })
	env.set("LDE_LUA", "/somewhere/lua")
	const output = succeed({ "--lua", "-e", "x = 1", "before.lua" }, dir)
	env.set("LDE_LUA", nil)
	test.equal(output, "-3\t/somewhere/lua\tx = 1\n")
end)

test.it("the repl keeps local variables, and goes on after an error", function()
	const output = cli({ "repl" }, EMPTY, { stdin = "local one = 1\nfunction two()\nreturn one + 1 end\nerror('oh')\ntwo()\n{ a = { 'x' } }\n'100%'\n" }).output
	test.includes(output, "oh")
	test.includes(output, "2\n{\n  a = {\n    [1] = \"x\"\n  }\n}")
	test.includes(output, '"100%"')
	test.equal(succeed({ "repl" }, EMPTY), "")
end)

test.it("-A is for lde in front of the command, and for the program behind it", function()
	const options = require("lde.cli.options")
	test.deepEqual({ options.split({ "-C", "dir", "-A", "sync" }) }, { { "-C", "dir", "--trust", "sync" }, {} })
	test.deepEqual({ options.split({ "run", "-A" }) }, { { "run", "-A" }, {} })
	test.deepEqual({ options.split({ "x", "name", "-A" }) }, { { "x", "name" }, { "-A" } })
	test.deepEqual({ options.split({ "--lua", "-A" }) }, { { "--lua", "-A" }, {} })
end)

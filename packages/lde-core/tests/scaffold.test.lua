const test = require("lde-test")
const env = require("env")
const fs = require("fs")
const path = require("path")
const project = require("tests.lib.project")
const scaffold = require("lde-core.scaffold")

test.it("makes a project with a repository", function()
	const dir = path.join(env.tmpdir(), "fresh")
	const package = scaffold(dir)
	test.match(package:readConfig(), { name = "fresh", version = "0.1.0" })
	for _, name in ipairs({ "src/init.lua", "lye.json", ".gitignore" }) do
		test.truthy(fs.exists(path.join(dir, name)), name)
	end
	test.truthy(require("git2-sys").discover(dir))
	test.falsy(pcall(scaffold, dir), "there is one already")

	const teal = path.join(env.tmpdir(), "typed")
	const typed = scaffold(teal, { language = "teal", type = "library", name = "other" })
	test.equal(typed:getName(), "other")
	test.truthy(typed:readConfig().scripts?.check)
	test.includes(fs.read(path.join(teal, "src", "init.tl")) or "", "function M.greet(name: string)")
	test.truthy(fs.exists(path.join(teal, "tlconfig.lua")))
	test.falsy(fs.exists(path.join(teal, "lye.json")))
end)

test.it("only configures lua-language-server if it is all there is", function()
	const programs = project.write("programs", { ["readme"] = "" })
	const before = env.var("PATH")
	env.set("PATH", programs)
	const extension = jit.os == "Windows" and ".exe" or ""
	const expected = { none = "lye.json", ["lua-language-server"] = ".luarc.json", lye = "lye.json" }
	for _, name in ipairs({ "none", "lua-language-server", "lye" }) do
		fs.write(path.join(programs, name .. extension), "")
		const dir = path.join(env.tmpdir(), "checked-" .. name)
		scaffold(dir)
		for _, file in ipairs({ "lye.json", ".luarc.json" }) do
			test.equal(fs.exists(path.join(dir, file)), file == expected[name], name .. ": " .. file)
		end
	end
	env.set("PATH", before)
end)

test.it("tells agents how to check Lua, and not Teal", function()
	const programs = project.write("agents", { ["codex" .. (jit.os == "Windows" and ".exe" or "")] = "" })
	const before = env.var("PATH")
	env.set("PATH", programs)
	for language, isChecked in pairs({ lua = true, teal = false }) do
		const dir = path.join(env.tmpdir(), "agent-" .. language)
		scaffold(dir, { language = language, name = "game" })
		const text = fs.read(path.join(dir, "AGENTS.md")) or ""
		test.includes(text, 'require("game.player")')
		test.equal(text:find("lde x lye check", 1, true) ~= nil, isChecked)
	end
	env.set("PATH", before)
end)

test.it("keeps what is there", function()
	const dir = project.write("used", { ["src/main.lua"] = "", [".gitignore"] = "*.log", [".luarc.json"] = "own", ["inner/x"] = "" })
	scaffold(dir)
	test.equal(fs.read(path.join(dir, ".gitignore")), "*.log\n/.lye/\n/target/\n")
	test.equal(fs.read(path.join(dir, ".luarc.json")), "own")
	test.falsy(fs.exists(path.join(dir, "src", "init.lua")))
	scaffold(path.join(dir, "inner"))
	test.falsy(fs.exists(path.join(dir, "inner", ".git")), "it is in a repository already")
end)

test.it("refuses names and kinds which cannot work", function()
	for index, options in ipairs({ { name = "tests" }, { name = "a b" }, { name = "a/b" }, { type = "x" }, { language = "x" } }) do
		const dir = path.join(env.tmpdir(), "refused" .. index)
		test.falsy(pcall(scaffold, dir, options))
		test.falsy(fs.exists(dir))
	end
end)

const test = require("lde-test")
const fs = require("fs")
const path = require("path")
const process = require("process")
const env = require("env")
const build = require("lde-core.build")
const bundle = require("lde-core.bundle")
const errors = require("lde-core.base.error")
const modules = require("lde-core.bundle.modules")
const project = require("tests.lib.project")

---@param text string
---@param dir string
---@param args string[]?
---@return string output
local function run(text, dir, args)
	const file = path.join(dir, "bundled.lua")
	fs.write(file, text)
	const code, output, err = process.exec(assert(env.execPath()), { "--lua", file, unpack(args or {}) }, { cwd = env.tmpdir() })
	test.equal(code, 0, err)
	return ((output or ""):gsub("\r\n", "\n"))
end

test.it("has each module under all of its names, and nothing else", function()
	const package, dir = project.create("app", { bin = "cli.tl", features = { off = { "app.unused" } } }, {
		["src/init.lua"] = "return 'app'", ["src/cli.lua"] = "return 1", ["src/deep/init.lua"] = "", ["src/unused.lua"] = "",
		["src/a.test.lua"] = "", ["target/tests/x.lua"] = "", ["target/.cache/x.lua"] = "", ["target/flat.lua"] = "",
		["target/both.lua"] = "return require('both.init')", ["target/both/init.lua"] = "",
	})
	build.run(package)
	const names = {} ---@type string[]
	for index, module in ipairs(modules.collect(package)) do
		names[index] = table.concat({ module.name, unpack(module.aliases) }, "=") .. " " .. module.file:gsub("\\", "/")
	end
	test.deepEqual(names, {
		"app=app.init src/init.lua", "app.cli src/cli.lua", "app.deep=app.deep.init src/deep/init.lua", "both both.lua",
		"both.init both/init.lua", "flat flat.lua",
	})
	test.equal(modules.getMain(package), "app.cli")
	test.truthy(dir)
end)

test.it("runs from any directory, as text and as bytecode, with any text in it", function()
	const package, dir = project.create("bundled", {}, {
		["src/init.lua"] = "local text = require('bundled.text') print(#text, text:byte(1, -1)) print(...) return {}",
		["src/text.lua"] = 'return "\\0\\r\\n\\"\\\\\t\255" --\r\n',
	})
	build.run(package)
	for _, isBytecode in ipairs({ false, true }) do
		const text = bundle.make(package, isBytecode)
		test.equal(text, bundle.make(package, isBytecode), "it is the same each time")
		test.equal(run(text, dir, { "arg" }), "7\t0\t13\t10\t34\t92\t9\t255\narg\n")
	end
end)

test.it("writes native libraries beside itself, and only if they are new", function()
	const extension = jit.os == "Windows" and "dll" or "so"
	const package, dir = project.create("carrying", {}, {
		["src/init.lua"] = "print(package.cpath:match('[^;]*'))",
	})
	build.run(package)
	const file = path.join(dir, ".lde-native", "dep", "lib." .. extension)
	---@param content string
	---@return string
	local function make(content) return bundle.make(package, true, { ["dep/lib." .. extension] = content }) end
	test.includes(run(make("one\r\n\0"), dir), ".lde-native")
	test.equal(fs.read(file), "one\r\n\0")
	fs.write(file .. ".tmp", "untouched")
	run(make("one\r\n\0"), dir)
	test.equal(fs.read(file .. ".tmp"), "untouched", "it was not written again")
	run(make("two"), dir)
	test.equal(fs.read(file), "two")
end)

test.it("a mistake in a module is said with its file and line", function()
	const package = project.create("mistaken", {}, { ["src/broken.lua"] = "\nlocal = 1" })
	build.run(package)
	const isDone, err = pcall(bundle.make, package, true)
	test.falsy(isDone)
	test.includes(errors.message(err), "Failed to compile " .. path.join("src", "broken.lua") .. ":2: ")
end)

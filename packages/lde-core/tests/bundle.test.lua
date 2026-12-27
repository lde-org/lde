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

test.it("what only the tests need is not in it, wherever a rock has put it", function()
	const install = require("lde-core.install")
	project.create("needed", {}, { ["src/init.lua"] = "return 'needed'" })
	project.create("for-tests", {}, { ["src/init.lua"] = "return 1" })
	---@param name string
	---@param contents table<string, string>
	local function rock(name, contents)
		const lines, files = {}, {} ---@type string[], table<string, string>
		for module, content in pairs(contents) do
			lines[#lines + 1] = ('["%s"] = "%s.lua"'):format(module, module)
			files[module .. ".lua"] = content
		end
		files[name .. "-1.0-1.rockspec"] = ('package = "%s" version = "1.0-1" source = { url = "x" } build = { type = "builtin", modules = { %s } }')
			:format(name, table.concat(lines, ", "))
		return project.write(name, files)
	end
	rock("shipped-rock", { ["shipped-rock.main"] = "return 1", ["beside"] = "return 1" })
	rock("test-rock", { ["test-rock.main"] = "return 1", ["shipped-rock.plugin"] = "return 1", ["alone"] = "return 1" })
	const package = project.create("shipping", {
		dependencies = { needed = { path = "../needed" }, ["shipped-rock"] = { path = "../shipped-rock", rockspec = "shipped-rock-1.0-1.rockspec" } },
		devDependencies = { ["for-tests"] = { path = "../for-tests" }, ["test-rock"] = { path = "../test-rock", rockspec = "test-rock-1.0-1.rockspec" } },
	})
	install.dependencies(package)
	install.devDependencies(package)
	build.run(package)
	const names = {} ---@type string[]
	for index, module in ipairs(modules.collect(package)) do names[index] = module.name end
	test.deepEqual(names, { "beside", "needed", "shipped-rock.main", "shipping" })
	test.truthy(fs.exists(path.join(package:getModulesDir(), "alone.lua")), "the tests have it")
end)

test.it("whoever looks for a module in it gets it as it is, and can give it another environment", function()
	const package, dir = project.create("looking", {}, {
		["src/init.lua"] = "local part = package.loaders[1]('looking.part') setfenv(part, { word = 'given' }) print(part('part'), pcall(require, 'none') == false)",
		["src/part.lua"] = "return word .. ' ' .. ...",
	})
	build.run(package)
	for _, isBytecode in ipairs({ false, true }) do test.equal(run(bundle.make(package, isBytecode), dir), "given part\ttrue\n") end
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

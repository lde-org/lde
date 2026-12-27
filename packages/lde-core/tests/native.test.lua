const test = require("lde-test")
const fs = require("fs")
const path = require("path")
const process = require("process")
const sea = require("sea")
const target = require("lde-core.base.target")
const extensions = require("lde-core.native.extensions")
const libraryExports = require("lde-core.native.library-exports")
const toolchain = require("lde-core.native.toolchain")
const project = require("tests.lib.project")

const SOURCE = [[
	#ifdef _WIN32
	#define EXPORT __declspec(dllexport)
	#define HIDDEN static
	#else
	#define EXPORT
	#define HIDDEN __attribute__((visibility("hidden")))
	#endif
	EXPORT int shown(int value) { return value + 1; }
	EXPORT int number = 42;
	HIDDEN int hidden(int value) { return value; }
	int user(int value);
	EXPORT int user(int value) { return hidden(value); }
]]

---@param dir string
---@return string file
local function compile(dir)
	const file = path.join(dir, "library." .. (jit.os == "Windows" and "dll" or jit.os == "OSX" and "dylib" or "so"))
	const args = { "-shared", "-o", file, path.join(dir, "library.c") }
	if jit.os ~= "Windows" then args[#args + 1] = "-fPIC" end
	const code, _, err = process.exec(toolchain.getCCBin(), args)
	test.equal(code, 0, err)
	return file
end

test.it("reads what a library exports, and never beyond a broken one", function()
	const file = compile(project.write("library", { ["library.c"] = SOURCE }))
	const found = assert(libraryExports.exports(file))
	test.equal(found.shown, "func")
	test.equal(found.number, "data")
	test.equal(found.hidden, nil)

	const content = assert(fs.read(file))
	const broken = file .. ".broken"
	for size = 4, 4096, 61 do
		fs.write(broken, content:sub(1, size))
		const exported, err = libraryExports.exports(broken)
		test.truthy(exported == nil or type(err) == "nil")
	end
	-- Every field of the headers says something impossible once.
	for offset = 16, 400, 4 do
		fs.write(broken, content:sub(1, offset) .. "\255\255\255\127" .. content:sub(offset + 5))
		libraryExports.exports(broken)
	end
	const _, err = libraryExports.exports(project.write("text", { ["a.txt"] = "no library" }) .. "/a.txt")
	test.includes(err or "", "unrecognized")
end)

test.it("another target has another compiler, or tells it", function()
	test.equal(toolchain.getTargetFlag(), nil)
	target.set(assert(sea.getTarget(jit.arch == "arm64" and "linux-x86-64" or "linux-aarch64")))
	const flag, triple, command = toolchain.getTargetFlag(), toolchain.getTargetTriple(), toolchain.getCCCommand()
	target.set(nil)
	test.equal(flag, "--target=" .. triple)
	test.includes(command, assert(flag))
end)

test.it("finds the native libraries of all packages, without those of features that are off", function()
	const extension = assert(extensions.extsFor(extensions.hostPlatform())[1])
	const package, dir = project.create("scanned", { features = { extra = { "scanned.optional" } } }, {
		["target/scanned/fast." .. extension] = "", ["target/scanned/optional." .. extension] = "",
		["target/dep/lib/inner." .. extension] = "", ["target/dep/readme.txt"] = "",
	})
	const names = {} ---@type table<string, true>
	const files = extensions.scan(path.join(dir, "target"), {
		exts = extensions.extsFor(extensions.hostPlatform()), rootName = "scanned",
		isShipped = || -> true, excludesFor = require("lde-core.package.features").resolverFor(package),
	})
	for _, file in ipairs(files) do names[file.name] = true end
	test.deepEqual(names, { ["scanned.fast"] = true, ["dep.lib.inner"] = true })
end)

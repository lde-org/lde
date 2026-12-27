const test = require("lde-test")
const fs = require("fs")
const errors = require("lde-core.base.error")
const path = require("path")
const process = require("process")
const sea = require("sea")
const target = require("lde-core.base.target")
const extensions = require("lde-core.native.extensions")
const staticLibrary = require("lde-core.native.static-library")
const toolchain = require("lde-core.native.toolchain")
const project = require("tests.lib.project")

const EXTENSION = assert(extensions.extsFor(extensions.hostPlatform())[1])
const IS_X64 = jit.arch == "x64"

---@param machine integer
---@return string
local function elf(machine) return "\127ELF\2\1\1" .. ("\0"):rep(9) .. string.char(1, 0, machine, 0) end

const OWN_OBJECT = elf(IS_X64 and 62 or 183)

--- A package with a compiled library, and files beside it in target/<name>.
---@param name string
---@param library string
---@param files table<string, string>
---@return lde.Package
---@return string outputDir
local function create(name, library, files)
	const package, dir = project.create(name, {}, { ["src/one.c"] = "int lde_one(void) { return 1; }" })
	const outputDir = path.join(dir, "target", name)
	project.write(path.join(name, "target", name), files)
	fs.mkdirAll(outputDir)
	const args = { "-shared", "-o", path.join(outputDir, library), path.join(dir, "src", "one.c") }
	if jit.os ~= "Windows" then args[#args + 1] = "-fPIC" end
	const code, _, err = process.exec(toolchain.getCCBin(), args)
	test.equal(code, 0, err)
	return package, outputDir
end

---@param package lde.Package
---@param extension string?
---@return lde.staticlib.Collected
local function collect(package, extension)
	return staticLibrary.collect(package, extensions.scan(package:getModulesDir(), {
		exts = { extension or EXTENSION }, rootName = package:getName(), isShipped = || -> true, excludesFor = || -> nil,
	}))
end

test.it("links the objects build.lua told about, and embeds a library it knows nothing about", function()
	const package, outputDir = create("told", "one." .. EXTENSION, { ["one.o"] = OWN_OBJECT })
	const unknown = collect(package)
	test.equal(#unknown.shared, 1)
	test.includes(unknown.fellBack[1]?.reason or "", "no object files")

	staticLibrary.writeMeta(outputDir, "one." .. EXTENSION, { objects = { "one.o" }, libs = { "-lm" }, libdirs = {} })
	const known = collect(package)
	test.equal(known.fellBack[1]?.reason, nil)
	test.equal(#known.shared, 0)
	test.equal(path.basename(known.objects[1] or ""), "one.o")
	test.equal(known.artifacts[1]?.symbols[1]?.name, "lde_one")
end)

test.skipUnless(jit.os == "Windows")("waits for a file which another program holds for a moment", function()
	const metadata = require("lde-core.native.static-library.metadata")
	const dir = project.write("held", {})
	metadata.write(dir, "one.dll", { objects = { "one.o" }, libs = {} })
	const file, marker = path.join(dir, metadata.DIR, "one.dll.meta"), path.join(dir, "marker")
	const holder = assert(process.spawn("powershell", { "-NoProfile", "-Command",
		("$held = [IO.File]::Open('%s', 'Open', 'ReadWrite', 'None'); New-Item '%s' | Out-Null; Start-Sleep -Milliseconds 700; $held.Close()")
			:format(file, marker) }, { stdout = "null", stderr = "null" }))
	while not fs.exists(marker) and holder:poll() == nil do require("util.system").sleep(10) end
	test.equal(fs.read(file), nil, "it is held")
	test.equal(metadata.read(dir, "one.dll")?.objects[1], "one.o")
	holder:wait()
end)

test.it("of two libraries with a function of the same name, only one is linked", function()
	const package, outputDir = create("conflicting", "one." .. EXTENSION, {})
	---@param name string
	---@param code string
	local function add(name, code)
		const source = path.join(outputDir, name .. ".c")
		fs.write(source, code)
		const object, library = path.join(outputDir, name .. ".o"), path.join(outputDir, name .. "." .. EXTENSION)
		const pic = jit.os == "Windows" and "-O1" or "-fPIC"
		test.equal(process.exec(toolchain.getCCBin(), { "-c", pic, source, "-o", object }), 0)
		test.equal(process.exec(toolchain.getCCBin(), { "-shared", object, "-o", library }), 0)
		staticLibrary.writeMeta(outputDir, name .. "." .. EXTENSION, { objects = { name .. ".o" }, libs = {}, libdirs = {} })
	end
	fs.delete(path.join(outputDir, "one." .. EXTENSION))
	add("a", "int lde_same(void) { return 1; } static int lde_own(void) { return 1; } int lde_a(void) { return lde_own(); }")
	add("b", "int lde_same(void) { return 2; }")
	add("c", "static int lde_own(void) { return 3; } int lde_c(void) { return lde_own(); }")
	add("d", "int luaL_setfuncs(void) { return 4; }")
	if jit.os ~= "Windows" then add("e", "int dladdr(void *, void *); int lde_e(void) { return dladdr(0, 0); }")
		add("f", "int dladdr(void *, void *); const char *lde_f(void) { return dladdr(0, 0) ? 0 : \"lde_sym\"; }")
	end

	const collected = collect(package)
	const reasons = {} ---@type table<string, string>
	for _, library in ipairs(collected.fellBack) do reasons[library.name:match("%w+$") or ""] = library.reason end
	test.includes((reasons.a or "") .. (reasons.b or ""), "it defines lde_same, and so does '")
	test.falsy(reasons.a and reasons.b, "one of them is linked")
	test.equal(reasons.c, nil, "what is static belongs to one file")
	test.includes(reasons.d or "", "so does LuaJIT")
	if jit.os ~= "Windows" then test.includes(reasons.e or "", "the file it is in") end
	test.equal(reasons.f, nil, "it knows what a program of lde is like")
	test.equal(#collected.shared, #collected.fellBack)
end)

test.it("modules of which each has the same functions are all linked, and are what Lua calls", function()
	const package, outputDir = create("sharing", "one." .. EXTENSION, {})
	fs.delete(path.join(outputDir, "one." .. EXTENSION))
	---@param name string
	---@param code string
	---@param object string?
	---@return string object
	local function compile(name, code, object)
		const source = path.join(outputDir, name .. ".c")
		object = object or name .. ".o"
		fs.write(source, code)
		test.equal(process.exec(toolchain.getCCBin(), { "-c", jit.os == "Windows" and "-O1" or "-fPIC", source, "-o", path.join(outputDir, object) }), 0)
		return object
	end
	---@param name string
	---@param objects string[]
	local function link(name, objects)
		const args = { "-shared", "-o", path.join(outputDir, name .. "." .. EXTENSION) } ---@type string[]
		for _, object in ipairs(objects) do args[#args + 1] = path.join(outputDir, object) end
		test.equal(process.exec(toolchain.getCCBin(), args), 0)
		staticLibrary.writeMeta(outputDir, name .. "." .. EXTENSION, { objects = objects, libs = {} })
	end
	-- The same file is compiled once for each module.
	const helper = "int lde_helper(void) { return 1; }"
	link("first", { compile("first", "int lde_helper(void); int luaopen_sharing_first(void *L) { return lde_helper(); }"), compile("help", helper, "help1.o") })
	link("a-second", { compile("second", "int lde_helper(void); int luaopen_second(void *L) { return lde_helper(); }"), compile("help", helper, "help2.o") })
	test.equal(#collect(package).objects, 3, "the helper is there once")
	-- And another one with the same name.
	if jit.os ~= "Windows" then
		link("third", { compile("third", "int lde_helper(void) { return 3; } int luaopen_sharing_third(void *L) { return lde_helper(); }") })
	end

	const collected = collect(package)
	test.equal(collected.fellBack[1]?.reason, nil)
	const openers = {} ---@type table<string, string>
	for _, artifact in ipairs(collected.artifacts) do openers[artifact.name] = artifact.module or "none" end
	test.equal(openers["sharing.first"], "luaopen_sharing_first")
	test.equal(openers["sharing.a-second"], "luaopen_second")
	if jit.os ~= "Windows" then test.equal(openers["sharing.third"], "luaopen_sharing_third") end
end)

test.it("does not take along a library of another architecture", function()
	const package, outputDir = create("foreign-library", "one." .. EXTENSION, {})
	fs.write(path.join(outputDir, "one." .. EXTENSION), elf(62))
	target.set(assert(sea.getTarget("linux-aarch64")))
	const isDone, err = pcall(collect, package)
	target.set(nil)
	test.falsy(isDone)
	test.includes(errors.message(err) or "", "was built for x86_64, not aarch64")
end)

test.it("refuses objects of another architecture", function()
	const package, outputDir = create("foreign", "one." .. EXTENSION, {})
	staticLibrary.writeMeta(outputDir, "one." .. EXTENSION, { objects = { "one.o" }, libs = {}, libdirs = {} })
	target.set(assert(sea.getTarget("linux-aarch64")))
	const reasons = {} ---@type table<string, string>
	const objects = {
		["ELF x86"] = elf(62), ["ELF arm"] = elf(183),
		["Mach-O x86"] = "\207\250\237\254\7\0\0\1", ["Mach-O arm"] = "\207\250\237\254\12\0\0\1",
		["COFF x86"] = "\100\134", ["COFF arm"] = "\100\170",
	}
	const isDone, err = pcall(function()
		const library = path.join(outputDir, "one." .. EXTENSION)
		const real = assert(fs.read(library))
		for name, content in pairs(objects) do
			-- What cannot be linked is taken along, so that one has to be right.
			fs.write(library, name:find("arm") and real or elf(183))
			fs.write(path.join(outputDir, "one.o"), content)
			reasons[name] = collect(package).fellBack[1]?.reason or "none"
		end
	end)
	target.set(nil)
	test.truthy(isDone, tostring(err))
	for name, reason in pairs(reasons) do
		test.equal(reason, name:find("arm") and "none" or "objects were built for x86_64, not aarch64", name)
	end
end)

test.it("finds the objects in the files of CMake, also of a library with a version in its name", function()
	const package = create("ninja", "libone.dylib", {
		["build/CMakeCache.txt"] = "CMAKE_BUILD_TYPE:STRING=Release\n",
		["build/one.o"] = OWN_OBJECT, ["build/other.o"] = OWN_OBJECT,
		["build/build.ninja"] = "build lib/libone.4.8.0.dylib: C_LINKER one.o\n\tLINK_LIBRARIES = -framework Foo -weak_framework Bar -lm\n"
			.. "build lib/libone-extra.1.dylib: C_LINKER other.o\n\tLINK_LIBRARIES = -lz\n"
			.. "build lib/libone.4.dylib lib/libone.dylib: CMAKE_SYMLINK_LIBRARY lib/libone.4.8.0.dylib\n",
	})
	const found = collect(package, "dylib")
	test.equal(found.fellBack[1]?.reason, nil)
	test.equal(#found.objects, 1)
	test.deepEqual(found.libs, { "-Wl,-framework,Foo", "-Wl,-weak_framework,Bar", "-lm" })
end)

test.it("finds the objects in a CMake project for make, where Windows has them in files of their own", function()
	const package = create("made", "one.dll", {
		["build/CMakeCache.txt"] = "CMAKE_BUILD_TYPE:STRING=Release\n",
		["build/lib/one.o"] = OWN_OBJECT, ["build/util/two.o"] = OWN_OBJECT, ["build/example/example.o"] = OWN_OBJECT,
		["build/lib/CMakeFiles/one.dir/objects.a"] = "",
		["build/example/CMakeFiles/example.dir/link.txt"] = "cc example.o -o example.exe ../libone.dll.a\n",
		["build/lib/CMakeFiles/one.dir/objects1.rsp"] = "one.o ../util/two.o\n",
		["build/lib/CMakeFiles/one.dir/linkLibs.rsp"] = " -lws2_32 -lcrypt32 \n",
		["build/lib/CMakeFiles/one.dir/link.txt"] = "ar qc CMakeFiles\\one.dir/objects.a @CMakeFiles\\one.dir\\objects1.rsp\n"
			.. "cc -shared -o ..\\libone.dll -Wl,--whole-archive CMakeFiles\\one.dir/objects.a @CMakeFiles\\one.dir\\linkLibs.rsp\n",
	})
	const found = collect(package, "dll")
	test.equal(found.fellBack[1]?.reason, nil)
	test.equal(#found.objects, 2)
	test.deepEqual(found.libs, { "-lws2_32", "-lcrypt32" })
end)

test.it("an app for iOS must not have a library which cannot be linked", function()
	const package = create("prebuilt", "one.so", {})
	target.set(assert(sea.getTarget("ios-aarch64-app")))
	const isDone, err = pcall(collect, package, "so")
	target.set(nil)
	test.falsy(isDone)
	test.includes(tostring(err), "forbids loading code")
	test.includes(tostring(err), "prebuilt")
end)

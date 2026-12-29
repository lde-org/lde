const test = require("lde-test")
const fs = require("fs")
const path = require("path")
const process = require("process")

const ObjectStore = require("lde-build.object-store")
const depfile = require("lde-build.depfile")
const library = require("lde-build.library")
const shell = require("lde-core.native.shell")
const project = require("tests.lib.project")

const isPossible = jit.os == "Linux" and process.exec("clang", { "--version" }) == 0

---@class tests.ObjectBuild
---@field dir string
---@field write fun(file: string, text: string)
---@field compile fun(flags: string[]?, sources: string[]?): integer, lde.build.Job # How often the compiler had to work.
---@field run fun(): string # What a program of the first object prints.

--- A directory with sources, and a compiler which counts. Each build has a new store object, like another process.
---@param name string
---@param files table<string, string>
---@return tests.ObjectBuild
local function create(name, files)
	const dir = project.write(name, files)
	const compiler, log = path.join(dir, "cc.sh"), path.join(dir, "log.txt")
	fs.write(compiler, "#!" .. shell.getShellPath() .. "\ncase \"$1\" in -\\#*) ;; *) echo x >> '" .. log .. "' ;; esac\nexec clang \"$@\"\n")
	fs.chmod(compiler, tonumber("755", 8))
	return {
		dir = dir,
		write = function(file, text)
			fs.mkdirAll(path.dirname(path.join(dir, file)))
			fs.write(path.join(dir, file), text)
		end,
		compile = function(flags, sources)
			const objects = {} ---@type string[]
			for index, source in ipairs(sources or { "main.c" }) do objects[index] = source:gsub("%.%w+$", ".o") .. "" end
			fs.write(log, "")
			const job = library.start({
				output = dir, compiled = objects, compiler = compiler, sources = sources or { "main.c" }, libraries = {},
				process = { cwd = dir, stdout = "pipe", stderr = "pipe" }, compile = flags or {},
				store = ObjectStore.new(path.join(dir, "store"), "clang", { dir }),
				getExtraFlags = |_source, object| -> depfile.flags(object .. ".d"),
			})
			job:finish()
			return #(fs.read(log) or "") / 2, job
		end,
		run = function()
			assert(process.exec("clang", { "main.o", "-o", "program" }, { cwd = dir }) == 0)
			const _, printed = process.exec(path.join(dir, "program"), {})
			return printed or ""
		end,
	}
end

const PRINT = '#include <stdio.h>\n#include "value.h"\nint main(void) { printf("%d", VALUE); return 0; }\n'

test.skipIf(not isPossible)("an object is compiled once, and comes back with its depfile and its warnings", function()
	const build = create("once", { ["main.c"] = PRINT .. "#warning careful\n", ["value.h"] = "#define VALUE 1" })
	const first, before = build.compile()
	test.equal(first, 1)
	fs.delete(path.join(build.dir, "main.o"))
	fs.delete(path.join(build.dir, "main.o.d"))

	const second, after = build.compile()
	test.equal(second, 0)
	test.equal(build.run(), "1")
	test.includes(after.stderr, "careful")
	test.equal(after.stderr, before.stderr)
	test.includes(assert(fs.read(path.join(build.dir, "main.o.d"))), "value.h")
end)

test.skipIf(not isPossible)("a changed source, header or flag makes another object, and the old one is still there", function()
	const build = create("changed", { ["main.c"] = PRINT, ["value.h"] = "#define VALUE 1" })
	build.compile()
	build.write("value.h", "#define VALUE 2")
	test.equal(build.compile(), 1)
	test.equal(build.run(), "2")
	build.write("value.h", "#define VALUE 1")
	test.equal(build.compile(), 0, "as it was at first")
	test.equal(build.run(), "1")

	build.write("main.c", PRINT:gsub("%%d", "<%%d>") .. "")
	test.equal(build.compile(), 1)
	test.equal(build.run(), "<1>")
	test.equal(build.compile({ "-O2" }), 1)
	test.equal(build.compile({ "-DOTHER" }), 1)
end)

test.skipIf(not isPossible)("a new header which hides another one counts, though nothing that was read has changed", function()
	const build = create("hidden", { ["main.c"] = PRINT, ["second/value.h"] = "#define VALUE 1", ["first/other.h"] = "" })
	const flags = { "-Ifirst", "-I", "second" }
	build.compile(flags)
	test.equal(build.compile(flags), 0)
	build.write("first/value.h", "#define VALUE 2")
	test.equal(build.compile(flags), 1)
	test.equal(build.run(), "2")
	-- Beside the source it comes before all others.
	build.write("value.h", "#define VALUE 3")
	test.equal(build.compile(flags), 1)
	test.equal(build.run(), "3")
end)

test.skipIf(not isPossible)("a header counts which was only asked for", function()
	const build = create("asked", {
		["main.c"] = '#include <stdio.h>\n#if __has_include("extra.h")\n#define VALUE 2\n#else\n#define VALUE 1\n#endif\nint main(void) { printf("%d", VALUE); return 0; }\n',
	})
	build.compile()
	test.equal(build.compile(), 0)
	build.write("extra.h", "")
	test.equal(build.compile(), 1)
	test.equal(build.run(), "2")
end)

test.skipIf(not isPossible)("what cannot be told is always compiled: the time, foreign files, computed names", function()
	const main = "int main(void) { return 0; }\n"
	const build = create("untold", { ["value.h"] = "", ["data.bin"] = "x" })
	for _, code in ipairs({
		"const char *time = __TIME__;\n", '__asm__(".incbin \\"data.bin\\"");\n', '#define NAME "value.h"\n#include NAME\n',
		'/* */ #define NAME "value.h"\n/* */ # include NAME\n', '%:include "value.h"\n', "#include/**/\"value.h\"\n",
	}) do
		build.write("main.c", code .. main)
		test.equal(build.compile(), 1, code)
		test.equal(build.compile(), 1, code)
	end
	build.write("main.c", main)
	for _, flag in ipairs({ "--coverage", "-fprofile-generate", "-save-temps", "-includevalue.h" }) do
		build.compile({ flag })
		test.equal(build.compile({ flag }), 1, flag)
	end
end)

test.skipIf(not isPossible)("a comment about #include changes nothing", function()
	const build = create("comment", { ["main.c"] = "/* Some use\n   #include's own rules, or #include NAME. */\nint main(void) { return 0; }\n" })
	build.compile()
	test.equal(build.compile(), 0)
end)

test.skipIf(not isPossible)("an object which was cut off is compiled again", function()
	const build = create("cut", { ["main.c"] = PRINT, ["value.h"] = "#define VALUE 1" })
	build.compile()
	for file in fs.scan(path.join(build.dir, "store"), "**/*.o") do fs.write(path.join(build.dir, "store", file), "half") end
	test.equal(build.compile(), 1)
	test.equal(build.run(), "1")
end)

test.skipIf(not isPossible)("a source with an error fails each time, and the others are kept", function()
	const build = create("failing", { ["main.c"] = "int main(void) { return x; }\n", ["good.c"] = "int good;\n" })
	for _ = 1, 2 do
		const _count, job = build.compile({}, { "good.c", "main.c" })
		test.includes(job.stderr, "undeclared identifier")
	end
	build.write("main.c", "int main(void) { return 0; }\n")
	test.equal(build.compile({}, { "good.c", "main.c" }), 1)
end)

test.skipIf(not isPossible)("a file outside of the build which is as new as the object is not trusted", function()
	const build = create("fresh", { ["main.c"] = '#include "../fresh-outside.h"\nint main(void) { return 0; }\n' })
	const outside = path.join(path.dirname(build.dir), "fresh-outside.h")
	fs.write(outside, "")
	const now, clock = os.time(), os.time
	os.time = || -> now
	-- In the second in which the compiler starts, and later.
	for _, time in ipairs({ now, now + 60 }) do
		project.setTime(outside, time)
		build.compile()
		test.equal(build.compile(), 1, "it may have been saved while the compiler ran")
	end
	os.time = clock
	project.setTime(outside, os.time() - 60)
	build.compile()
	test.equal(build.compile(), 0)
end)

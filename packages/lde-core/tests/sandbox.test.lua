--- What a build script tries to get out of its directories.
const test = require("lde-test")
const fs = require("fs")
const env = require("env")
const path = require("path")
const build = require("lde-core.build")
const errors = require("lde-core.base.error")
const project = require("tests.lib.project")
const sandbox = require("lde-core.sandbox")

const isIsolated = sandbox.isSupported()
const itIsolated = isIsolated and test.it or test.skip
const itOnUnix = isIsolated and jit.os ~= "Windows" and test.it or test.skip
const itOnWindows = jit.os == "Windows" and test.it or test.skip

test.skipUnless(env.var("ANDROID_ROOT") ~= nil and env.var("CI") == "true")("a container of Android has a sandbox like any other Linux", function()
	test.truthy(isIsolated)
end)

const secret = path.join(project.write("private", { ["secret.txt"] = "the secret" }), "secret.txt")

---@param code string
---@param files table<string, string>?
---@return string? err # nil if the build went well.
---@return string target
local function run(code, files)
	const all = { ["build.lua"] = ("local build, secret = require('lde-build'), %q\n"):format(secret) .. code } ---@type table<string, string>
	for file, content in pairs(files or {}) do all[file] = content end
	fs.rmdir(path.join(env.tmpdir(), "attacker"))
	const package = project.create("attacker", {}, all)
	const isDone, err = pcall(build.run, package)
	return not isDone and errors.message(err) or nil, package:getTargetDir()
end

test.it("a build.lua has nothing of Lua that gets at files, programs or memory", function()
	const err, target = run([[
		local found = {}
		for _, name in ipairs({ "io", "ffi", "debug", "package", "load", "loadstring", "loadfile", "dofile", "getfenv", "setfenv", "newproxy", "collectgarbage" }) do
			local isThere, value = pcall(function() return _G[name] end)
			if isThere and value ~= nil then found[#found + 1] = name end
		end
		for _, name in ipairs({ "ffi", "io", "debug", "jit.util", "jit.opt", "string.buffer", "package", "table.new", "lua-sys", "../../private/secret", "fs" }) do
			if pcall(require, name) then found[#found + 1] = "require " .. name end
		end
		if string.dump or ("").dump then found[#found + 1] = "string.dump" end
		if jit.off or jit.attach then found[#found + 1] = "jit" end
		if getmetatable(_G) then found[#found + 1] = "the metatable of _G" end
		build:write("found.txt", table.concat(found, ", "))
	]])
	test.falsy(err)
	test.equal(fs.read(path.join(target, "found.txt")), "")
end)

test.it("a build.lua cannot use paths which lead out", function()
	const err, target = run([[
		local out = "../../../private/secret.txt"
		local function check(name, ...)
			if pcall(build[name], build, ...) then error(name .. " got out", 0) end
		end
		for _, file in ipairs({ secret, out }) do
			check("read", file)
			check("write", file, "changed")
			check("copy", file, "stolen.txt")
			check("copy", "init.lua", file)
			check("move", file, "stolen.txt")
			check("move", "init.lua", file)
			check("extract", file, "somewhere")
		end
		for _, file in ipairs({ secret, out, ".", ".." }) do check("delete", file) end
		check("scan", "../../..")
		check("read", build.packageDir .. "/../private/secret.txt")
		check("write", build.packageDir .. "/build.lua", "changed")
		check("fetch", "http://example.com/")
		check("fetch", "file:///etc/passwd")
		assert(build:read(build.packageDir .. "/lde.json"):find("attacker"))
	]])
	test.falsy(err)
	test.equal(fs.read(secret), "the secret")
	test.falsy(fs.exists(path.join(target, "stolen.txt")))
end)

itOnUnix("a link in the source of a package does not get anything in", function()
	const dir = project.write("attacker-links", { ["lde.json"] = { name = "attacker-links", version = "0.1.0" }, ["src/init.lua"] = "",
		["build.lua"] = "local build = require('lde-build') build:write('done.txt', tostring(pcall(build.read, build, 'stolen.txt')))" })
	fs.mklink(secret, path.join(dir, "src", "stolen.txt"))
	const package = assert(require("lde-core.package").open(dir))
	pcall(build.run, package)
	test.falsy(fs.read(path.join(package:getTargetDir(), "stolen.txt")) == "the secret" and not fs.islink(path.join(package:getTargetDir(), "stolen.txt")))
	test.falsy(fs.read(path.join(package:getTargetDir(), "done.txt")) == "true")
end)

itOnUnix("a source directory which is a link to another one gets nothing in", function()
	const dir = project.write("attacker-directory", { ["lde.json"] = { name = "attacker-directory", version = "0.1.0" },
		["build.lua"] = "require('lde-build'):write('done.txt', '')" })
	fs.rmdir(path.join(dir, "src"))
	fs.mklink(path.dirname(secret), path.join(dir, "src"))
	const package = assert(require("lde-core.package").open(dir))
	const isDone, err = pcall(build.run, package)
	test.falsy(isDone)
	test.includes(errors.message(err) or "", "leads out")
	test.falsy(fs.exists(path.join(package:getTargetDir(), "secret.txt")))
end)

itOnUnix("what a link of an earlier build leads to is not written to", function()
	const dir = project.write("attacker-leftover", { ["lde.json"] = { name = "attacker-leftover", version = "0.1.0" },
		["src/init.lua"] = "", ["src/stolen.lua"] = "changed", ["build.lua"] = "require('lde-build'):write('fine.txt', '')" })
	const package = assert(require("lde-core.package").open(dir))
	fs.mkdirAll(package:getTargetDir())
	fs.mklink(secret, path.join(package:getTargetDir(), "stolen.lua"))
	build.run(package)
	test.equal(fs.read(secret), "the secret")
	test.equal(fs.read(path.join(package:getTargetDir(), "stolen.lua")), "changed")
end)

itOnUnix("a build.lua cannot get out through a link", function()
	const err, target = run([[
		build:sh("ln -s '" .. secret .. "' link; ln -s '" .. secret .. "/..' directory; ln -s '" .. secret .. ".new' later")
		for _, file in ipairs({ "link", "later", "directory/secret.txt", "directory/new.txt", "directory/below/new.txt" }) do
			for _, name in ipairs({ "read", "write", "copy", "extract" }) do
				if pcall(build[name], build, file, "changed") then error(name .. " got out", 0) end
			end
			if pcall(build.copy, build, "init.lua", file) then error("copy got out", 0) end
		end
		if pcall(build.delete, build, "directory/secret.txt") then error("delete got out", 0) end
		if pcall(build.scan, build, "directory") then error("scan got out", 0) end
		build:sh("rm link directory later")
	]])
	test.falsy(err)
	test.equal(fs.read(secret), "the secret")
	test.falsy(fs.exists(secret .. ".new") or fs.exists(path.join(path.dirname(secret), "new.txt")))
	test.falsy(fs.exists(path.join(target, "changed")))
end)

itOnUnix("commands can neither read, write nor delete outside", function()
	const err, target = run([[
		local function try(name, command)
			local isDone = pcall(build.sh, build, command)
			if isDone then build:write("out-" .. name, "") end
		end
		try("read", "cat '" .. secret .. "'")
		try("write", "echo changed > '" .. secret .. "'")
		try("delete", "rm -f '" .. secret .. "' && test ! -e '" .. secret .. "'")
		try("link", "ln '" .. secret .. "' stolen.txt")
		try("source", "echo changed > '" .. build.packageDir .. "/build.lua'")
		try("list", "ls '" .. secret .. "/..'")
		try("variables", "test -n \"$LDE_TEST_TOKEN\"")
		build:sh("echo fine > fine.txt")
		build:sh("echo temporary > \"$TMPDIR/file\" && cat \"$TMPDIR/file\"")
	]])
	test.falsy(err)
	test.equal(fs.read(path.join(target, "fine.txt")), "fine\n")
	for name in assert(fs.readdir(target)) do test.falsy(name.name:find("^out%-"), name.name) end
	test.equal(fs.read(secret), "the secret")
	test.falsy(fs.exists(path.join(target, ".lde-tmp")))
end)

itOnWindows("commands of Windows can neither read, write nor delete outside, nor change settings", function()
	const err, target = run([[
		local function try(name, command)
			if pcall(build.sh, build, command) then build:write("out-" .. name, "") end
		end
		local package = build.packageDir:gsub("/", "\\")
		try("read", 'type "' .. secret .. '"')
		try("write", 'echo changed > "' .. secret .. '"')
		try("source", 'echo changed > "' .. package .. '\\build.lua"')
		try("list", 'dir "' .. secret:gsub("[^\\/]+$", "") .. '"')
		try("root", "mkdir %SystemDrive%\\lde-test-escaped")
		try("registry", "reg add HKCU\\Software\\lde-test-escaped /f")
		try("task", "schtasks /create /tn lde-test-escaped /tr calc /sc once /st 23:59 /f")
		pcall(build.sh, build, 'del /f "' .. secret .. '"')
		build:sh("echo fine > fine.txt")
		build:sh("echo temporary > %TEMP%\\file && type %TEMP%\\file")
	]])
	test.falsy(err)
	test.includes(fs.read(path.join(target, "fine.txt")) or "", "fine")
	for name in assert(fs.readdir(target)) do test.falsy(name.name:find("^out%-"), name.name) end
	test.equal(fs.read(secret), "the secret")
end)

itOnWindows("what is unpacked, moved or kept is open to the tools", function()
	const err, target = run([[
		build:write("first/deep/a.txt", "a")
		build:move("first", "second")
		build:sh("type second\\deep\\a.txt > one.txt")
		build:write("third/b.txt", "b")
		build:move("third", "second/third")
		build:sh("type second\\third\\b.txt > two.txt")
	]])
	test.falsy(err)
	test.equal(fs.read(path.join(target, "one.txt")), "a")
	test.equal(fs.read(path.join(target, "two.txt")), "b")
end)

itIsolated("the C compiler cannot read files of others", function()
	const err = run([[
		build:write("a.c", '#include "' .. secret .. '"')
		build:cc({ "-E", "a.c" })
	]])
	test.truthy(err)
	test.falsy((err or ""):find("the secret", 1, true))
end)

itOnUnix("a link that leads out is found after the build", function()
	test.includes(run("build:sh(\"ln -s '\" .. secret .. \"' stolen.lua\")") or "", "leads out")
end)

itIsolated("arguments for a tool are never options of lde", function()
	const evil = "io.open('escaped.txt', 'w'):close()"
	const err, target = run(([[
		build:write("evil.lua", "%s")
		for _, args in ipairs({ { "--lua", "evil.lua" }, { "-e", "%s" }, { "-C", "..", "--lua", "evil.lua" }, { "--tree", ".", "-e", "%s" } }) do
			pcall(build.cc, build, args)
		end
	]]):format(evil, evil, evil))
	test.falsy(err)
	test.falsy(fs.exists(path.join(target, "escaped.txt")))
end)

itIsolated("build:lua has all of Lua, but is locked in as well", function()
	const library = jit.os == "Windows" and "probe.dll" or "probe.so"
	const err, target = run(("build:write(%q, '') build:lua('generate.lua', 'argument')"):format(library), { ["src/generate.lua"] = ([[
		local ffi = require("ffi")
		local file = assert(io.open("made.txt", "w"))
		file:write(ffi.sizeof("int"), " ", ..., " ", tostring(io.open(%q)), " ", tostring(os.getenv("TMPDIR"):find(".lde-tmp", 1, true) ~= nil))
		local own = os.getenv("LDE_OUTPUT_DIR"):match("[^/\\]+$")
		file:write(" ", tostring(package.searchpath(own .. ".probe", package.cpath) ~= nil))
		file:close()
	]]):format(secret) })
	test.falsy(err)
	test.equal(fs.read(path.join(target, "made.txt")), "4 argument nil true true")
end)

---@param section string # `build` of the rockspec. $SECRET is the file which must stay secret.
---@param files table<string, string>?
---@return string? err
---@return fun(file: string): string? readInstalled
local function buildRock(section, files)
	fs.rmdir(path.join(env.tmpdir(), "attacking-rock"))
	const all = { ["attacking-1.0-1.rockspec"] = 'package = "attacking" version = "1.0-1" source = { url = "x" } build = '
		.. section:gsub("$SECRET", (secret:gsub("\\", "/"))) } ---@type table<string, string>
	for file, content in pairs(files or {}) do all[file] = content end
	const package = assert(require("lde-core.package").open(project.write("attacking-rock", all)))
	const isDone, err = pcall(build.run, package)
	return not isDone and errors.message(err) or nil, file -> fs.read(path.join(package:getModulesDir(), file))
end

itOnUnix("the commands of a rock are locked in", function()
	const err, read = buildRock([[{ type = "command", build_command = "cat '$SECRET' > $(LUADIR)/read.txt; echo changed > '$SECRET'; "
		.. "echo $LDE_TEST_TOKEN > $(LUADIR)/token.txt; "
		.. "echo fine > $(LUADIR)/fine.txt" }]])
	test.falsy(err)
	test.equal(read("fine.txt"), "fine\n")
	test.equal(read("read.txt"), "")
	test.equal(fs.read(secret), "the secret")
	test.includes(buildRock([[{ type = "command", build_command = "ln -s '$SECRET' $(LUADIR)/stolen.lua" }]]) or "", "leads out")
end)

itIsolated("a build backend, which is Lua of somebody else, is locked in", function()
	const err, read = buildRock('{ type = "evil" }', { ["target/luarocks/build/evil.lua"] = ([[
		return { run = function(rockspec)
			local file = assert(io.open(rockspec.variables.LUADIR .. "/seen.txt", "w"))
			file:write(rockspec.name, " ", tostring(io.open(%q)))
			file:close()
			return true
		end }
	]]):format(secret) })
	test.falsy(err)
	test.equal(read("seen.txt"), "attacking nil")
end)

test.it("a rockspec cannot name files outside of the rock", function()
	for _, section in ipairs({
		'{ type = "builtin", modules = { stolen = "../private/secret.txt" } }',
		'{ type = "none", install = { bin = { ["../../../escaped.txt"] = "a.lua" } } }',
		'{ type = "none", install = { bin = { "../private/secret.txt" } } }',
		'{ type = "builtin", modules = { a = "a.lua" }, extra_files = { ["../../../escaped.txt"] = "x" } }',
	}) do
		const err, read = buildRock(section, { ["a.lua"] = "" })
		test.truthy(err, section)
		test.falsy(read("stolen.lua") or read("attacking/secret.txt"), section)
	end
	test.falsy(fs.exists(path.join(env.tmpdir(), "escaped.txt")) or fs.exists(path.join(env.tmpdir(), "attacking-rock", "escaped.txt")))
end)

const itOnLinux = jit.os == "Linux" and itIsolated or test.skip
itOnLinux("tools have the internet, but no services of this machine", function()
	const err, target = run("build:lua('sockets.lua')", { ["src/sockets.lua"] = [[
		local ffi = require("ffi")
		ffi.cdef("int socket(int family, int kind, int protocol);")
		local file = assert(io.open("sockets.txt", "w"))
		for _, family in ipairs({ 1, 2, 10, 16, 40 }) do file:write(family, ffi.C.socket(family, family == 16 and 3 or 1, 0) >= 0 and "+ " or "- ") end
		file:close()
	]] })
	test.falsy(err)
	test.equal(fs.read(path.join(target, "sockets.txt")), "1- 2+ 10+ 16+ 40- ")
end)

test.it("says through which modules a build.lua gets to something that it cannot have", function()
	project.create("deep-user", {}, { ["src/init.lua"] = "return require('deep-user.store')", ["src/store.lua"] = "\nlocal ffi = require('ffi')" })
	const package = project.create("indirect", { dependencies = { ["deep-user"] = { path = "../deep-user" } } }, { ["build.lua"] = "require('deep-user')" })
	const isDone, err = pcall(require("lde-core.install").dependencies, package)
	test.truthy(isDone, tostring(err))
	const isBuilt, reason = pcall(build.run, package)
	test.falsy(isBuilt)
	test.includes(errors.message(reason):gsub("\\", "/"), "deep-user/store.lua:2: a build.lua cannot require 'ffi'")
	test.includes(errors.message(reason), "build.lua requires deep-user requires deep-user.store requires ffi")
end)

test.it("what the user works on may read all variables", function()
	env.set("LDE_TEST_TOKEN", "token")
	const err, target = run("build:write('token.txt', build:env('LDE_TEST_TOKEN'))")
	test.falsy(err)
	test.equal(fs.read(path.join(target, "token.txt")), "token")
	const hidden = run("local name = 'LDE_TEST_' .. 'TOKEN' build:env(name)")
	env.set("LDE_TEST_TOKEN")
	test.falsy(hidden, "what the user works on is their own")
end)

test.it("tools of the user are open to a build, but not the tokens beside them", function()
	const confinement = require("lde-core.build.confinement")
	const names = { "PATH", "HOME", "LDE_HOME" }
	const before = {} ---@type table<string, string?>
	for _, name in ipairs(names) do before[name] = env.var(name) end
	const home = assert(fs.realpath(project.write("user", {
		[".cargo/bin/cargo"] = "", [".cargo/credentials.toml"] = "", [".local/bin/ninja"] = "", [".local/share/keyrings/login"] = "",
		["cmake-4/bin/cmake"] = "", ["cmake-4/share/cmake/Modules/a.cmake"] = "", [".lde/lde"] = "", [".lde/auth.json"] = "", [".ssh/id"] = "",
	})))
	const separator = jit.os == "Windows" and ";" or ":"
	const places = {} ---@type string[]
	for _, dir in ipairs({ ".cargo/bin", ".local/bin", "cmake-4/bin", ".lde", "." }) do places[#places + 1] = path.normalize(path.join(home, dir)) end
	env.set("HOME", home)
	env.set("PATH", table.concat(places, separator))
	env.set("LDE_HOME", path.join(env.tmpdir(), "elsewhere"))
	const policy = confinement.forTools({ packageDir = "/p", outDir = "/o", cacheDir = "/c", temporaryDir = "/t", executable = "/e", readable = {}, modulesDir = "/m", isOwn = false }, {})
	for _, name in ipairs(names) do env.set(name, before[name]) end

	---@param file string
	---@return boolean
	local function isOpen(file)
		const whole = path.normalize(path.join(home, file))
		for _, dir in ipairs(policy.read) do
			if whole == dir or whole:sub(1, #dir + 1) == dir .. path.separator then return true end
		end
		return false
	end
	for _, file in ipairs({ ".cargo/bin/cargo", ".local/bin/ninja", "cmake-4/share/cmake/Modules/a.cmake" }) do test.truthy(isOpen(file), file) end
	for _, file in ipairs({ ".cargo/credentials.toml", ".local/share/keyrings/login", ".lde/auth.json", ".ssh/id" }) do test.falsy(isOpen(file), file) end
end)

test.it("a script that takes too much memory or time is stopped", function()
	const guest, outDir = require("lde-build.guest"), project.write("slow", { ["init.lua"] = "" })
	---@param code string
	---@return string
	local function fail(code)
		const state = require("lua-sys"):lde():new()
		const instance = require("lde-build.build").new({
			manifest = { name = "slow", version = "1", authors = {} }, outDir = outDir, packageDir = outDir, compiler = "cc", target = "",
			isWindows = false, features = {}, dependencies = {}, modulesDir = "", getLuajitDir = || -> "", request = || -> nil,
			getVariable = || -> nil, getCommit = || -> nil, usage = require("lde-build.usage").new({}, {}), getMake = || -> "make",
		})
		const isDone, err = pcall(guest.run, state --[[@as unknown]] --[[@as lde.build.GuestState]], instance, code, {
			findModule = || -> nil, show = || -> nil, seconds = 0.2, onTimeout = || -> error("too slow", 0),
		})
		state:close()
		test.falsy(isDone)
		return errors.message(err)
	end
	test.includes(fail("while true do end"), "too slow")
	test.includes(fail("local text = 'x' while true do text = text .. text end"), "memory")
end)

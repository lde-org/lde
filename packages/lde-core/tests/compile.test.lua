const test = require("lde-test")

const lde = require("lde-core")
const fs = require("fs")
const env = require("env")
local path = require("path")
const json = require("json")
const process = require("process")
const sea = require("sea")

local tmpBase = path.join(env.tmpdir(), "lde-compile-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

--- The release target name that is a native build for this host (nil for an unknown
--- host or an arch lde doesn't ship). `pairs` order is unspecified, and on Android an
--- APK target shares the host's platform/arch/libc but is never native, so match through
--- sea.isHostTarget, which rejects APK targets.
---@return string?
local function hostTargetName()
	for name, target in pairs(sea.targets) do
		if sea.isHostTarget(target) then return name end
	end
	return nil
end

--- Whether a target is a genuine cross compile through a plain clang
--- (`--target=<triple>`). Android targets are left out: their native code
--- needs the NDK's clang wrapper (it carries the bionic sysroot), which CI
--- hosts and most dev machines don't install.
---@param target sea.Target
local function isPlainCrossTarget(target)
	return not target.android and target.libc ~= "android" and not sea.isHostTarget(target)
end

--- Any release target that is not the host and cross-compiles through a plain
--- clang (a genuine cross compile).
---@return string
local function crossTargetName()
	for name, target in pairs(sea.targets) do
		if isPlainCrossTarget(target) then return name end
	end
	error("no cross target available on this host", 0)
end

---@param name string
local function makeApp(name)
	local dir = path.join(tmpBase, name)
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'print("' .. name .. '-ok")')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = name,
		version = "0.1.0",
		dependencies = {}
	}))
	return dir
end

--- Seed the LuaJIT dist cache for a target with a fake include/lua.h so a
--- compile skips the download (sea only checks for that file). Returns the
--- created dist dir for cleanup, or nil when a real dist was already cached.
---@param targetName string
local function fakeDistCache(targetName)
	local target = assert(sea.getTarget(targetName))
	local distName = table.concat({ "libluajit", target.platform, target.arch, target.libc }, "-")
	local distDir = path.join(sea.getLuajitCacheDir(), distName)
	if fs.exists(path.join(distDir, "include", "lua.h")) then
		return nil
	end
	fs.mkdirAll(path.join(distDir, "include"))
	fs.write(path.join(distDir, "include", "lua.h"), "")
	return distDir
end

--- Run `fn` with LDE_HOME pointed at a throwaway home under tmpBase, so the
--- fake dists seeded by tests land in a temp cache. The real cache lives in the
--- user lde dir (~/.lde/luajit) and is what actual compiles use: a faked
--- include/lua.h must never shadow a real dist there, and a fake left behind by
--- a failed run would outlive the test. Restores LDE_HOME and removes the fake
--- home afterwards either way.
---@param name string # unique per call: each fake home gets its own dir
---@param fn fun()
local function withFakeLdeHome(name, fn)
	local home = path.join(tmpBase, "lde-home-" .. name)
	local saved = env.var("LDE_HOME")
	env.set("LDE_HOME", home)
	local ok, err = pcall(fn)
	fs.rmdir(home)
	env.set("LDE_HOME", saved)
	if not ok then error(err, 0) end
end

test.it("compile: the LuaJIT dist cache follows LDE_HOME", function()
	local saved = env.var("LDE_HOME")
	local home = path.join(tmpBase, "lde-home-location")
	env.set("LDE_HOME", home)
	local cacheDir = sea.getLuajitCacheDir()
	env.set("LDE_HOME", saved)

	test.equal(cacheDir, path.join(home, "luajit"), "the dist cache belongs to the lde home")
end)

test.it("compile: the LuaJIT dist cache defaults to ~/.lde, not the temp dir", function()
	local saved = env.var("LDE_HOME")
	env.set("LDE_HOME", nil)
	local cacheDir = sea.getLuajitCacheDir()
	env.set("LDE_HOME", saved)

	local home = env.var("HOME") or env.var("USERPROFILE")
	test.truthy(home, "tests need HOME or USERPROFILE set")
	test.equal(cacheDir, path.join(assert(home), ".lde", "luajit"), "the temp dir is wiped on reboot")
end)

test.it("compile: native C module is loadable in compiled binary", function()
		local rockDir = path.join(tmpBase, "answer-rock")
		fs.mkdir(rockDir)
		fs.mkdir(path.join(rockDir, "csrc"))

		fs.write(path.join(rockDir, "csrc", "answer.c"), [[
#include <stddef.h>
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
extern void lua_pushinteger(lua_State *L, ptrdiff_t n);
extern void lua_createtable(lua_State *L, int narr, int nrec);
extern void lua_setfield(lua_State *L, int idx, const char *k);
extern void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n);
static int answer(lua_State *L) { lua_pushinteger(L, 52); return 1; }
int luaopen_answer(lua_State *L) {
	lua_createtable(L, 0, 1);
	lua_pushcclosure(L, answer, 0);
	lua_setfield(L, -2, "answer");
	return 1;
}
]])
		fs.write(path.join(rockDir, "answer-rock-1.0.0-1.rockspec"), [[
			package = "answer-rock"
			version = "1.0.0-1"
			source = { url = "git://example.com/answer-rock" }
			build = { type = "builtin", modules = { answer = "csrc/answer.c" } }
		]])

		local appDir = path.join(tmpBase, "answer-app")
		fs.mkdir(appDir)
		fs.mkdir(path.join(appDir, "src"))
		fs.write(path.join(appDir, "src", "init.lua"),
			'local m = require("answer"); assert(m.answer() == 52); print("ok")')
		fs.write(path.join(appDir, "lde.json"), json.encode({
			name = "answer-app",
			version = "0.1.0",
			dependencies = { ["answer-rock"] = { path = "../answer-rock" } }
		}))

		local app = lde.Package.open(appDir) ---@cast app -nil
		app:build()
		app:installDependencies()

		local binTmp = app:compile()
		local binPath = path.join(appDir, "answer-app")
		if jit.os == "Windows" then binPath = binPath .. ".exe" end
		fs.move(binTmp, binPath)
		if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end
		test.truthy(fs.exists(binPath), "compiled binary should exist")

		local _, stdout, stderr = process.exec(binPath, {})
		test.equal(stdout and stdout:gsub("%s+$", ""), "ok", "binary output: " .. tostring(stderr))
	end)

test.it("compile: the binary receives argv as varargs and in the global arg table", function()
	local dir = path.join(tmpBase, "argv-app")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), [[
local args = { ... }
print("n=" .. #args .. " first=" .. (args[1] or "none"))
print("arg=" .. type(arg) .. " arg0=" .. tostring(arg and arg[0]) .. " arg1=" .. tostring(arg and arg[1]))
]])
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "argv-app",
		version = "0.1.0",
		dependencies = {}
	}))

	local app = lde.Package.open(dir) ---@cast app -nil
	local binTmp = app:compile()
	local binPath = path.join(dir, "argv-app")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	fs.move(binTmp, binPath)
	if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end

	local code, stdout, stderr = process.exec(binPath, { "hi", "there" })
	test.truthy(code == 0, "compiled binary failed: " .. tostring(stderr))
	local out = stdout or ""
	test.includes(out, "n=2 first=hi", "varargs: " .. out)
	-- Stock Lua semantics: arg[0] is the executable, arg[1..] the arguments.
	test.includes(out, "arg=table arg0=" .. binPath .. " arg1=hi", "arg table: " .. out)
end)

test.it("compile: the binary runs the manifest bin entry point", function()
	local dir = path.join(tmpBase, "bin-app")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'print("WRONG-ENTRY")')
	fs.write(path.join(dir, "src", "cli.lua"), [[
print("cli:" .. (({ ... })[1] or "none") .. " arg:" .. tostring(arg and arg[1]))
]])
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "bin-app",
		version = "0.1.0",
		bin = "cli.lua",
		dependencies = {}
	}))

	local app = lde.Package.open(dir) ---@cast app -nil
	local binTmp = app:compile()
	local binPath = path.join(dir, "bin-app")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	fs.move(binTmp, binPath)
	if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end

	local code, stdout, stderr = process.exec(binPath, { "hi" })
	test.truthy(code == 0, "compiled binary failed: " .. tostring(stderr))
	test.equal(stdout and stdout:gsub("%s+$", ""), "cli:hi arg:hi",
		"the bin entry must run with its arguments: " .. tostring(stderr))
end)

test.it("compile: X/init.lua is preloaded as both X and X.init", function()
	-- package.path answers to both spellings, and rocks rely on it: lgi
	-- forwarders do require("lgi.init") while everything else does
	-- require("lgi"), so a bundle has to preload both.
	local rockDir = path.join(tmpBase, "initmod-rock-dir")
	fs.mkdir(rockDir)

	fs.write(path.join(rockDir, "initmod.lua"), 'return { from = "init" }')
	fs.write(path.join(rockDir, "initmod-rock-1.0.0-1.rockspec"), [[
		package = "initmod-rock"
		version = "1.0.0-1"
		source = { url = "git://example.com/initmod-rock" }
		build = { type = "builtin", modules = { ["initmod.init"] = "initmod.lua" } }
	]])

	local appDir = path.join(tmpBase, "initmod-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), [[
		local plain  = require("initmod")
		local dotted = require("initmod.init")
		print("plain=" .. plain.from .. " dotted=" .. dotted.from)
	]])
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "initmod-app",
		version = "0.1.0",
		dependencies = { ["initmod-rock"] = { path = "../initmod-rock-dir" } }
	}))

	local app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()

	local binTmp = app:compile()
	local binPath = path.join(appDir, "initmod-app")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	fs.move(binTmp, binPath)
	if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end
	test.truthy(fs.exists(binPath), "compiled binary should exist")

	local _, stdout, stderr = process.exec(binPath, {})
	test.equal(stdout and stdout:gsub("%s+$", ""), "plain=init dotted=init",
		"binary output: " .. tostring(stderr))
end)

test.it("compile: X.lua forwarder next to X/init.lua neither loops nor drops a name", function()
	local rockDir = path.join(tmpBase, "forward-rock-dir")
	fs.mkdir(rockDir)
	fs.mkdir(path.join(rockDir, "forward"))

	fs.write(path.join(rockDir, "forward.lua"), 'return require "forward.init"\n')
	fs.write(path.join(rockDir, "forward", "init.lua"), 'return { from = "init" }\n')
	fs.write(path.join(rockDir, "forward-rock-1.0.0-1.rockspec"), [[
		package = "forward-rock"
		version = "1.0.0-1"
		source = { url = "git://example.com/forward-rock" }
		build = { type = "builtin", modules = {
			["forward"] = "forward.lua",
			["forward.init"] = "forward/init.lua",
		} }
	]])

	local appDir = path.join(tmpBase, "forward-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), [[
		local viaForwarder = require("forward")
		local direct = require("forward.init")
		assert(viaForwarder == direct, "both names must resolve to the same module")
		print("forward=" .. direct.from)
		return { from = viaForwarder.from }
	]])
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "forward-app",
		version = "0.1.0",
		dependencies = { ["forward-rock"] = { path = "../forward-rock-dir" } }
	}))

	local app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()

	local binTmp = app:compile()
	local binPath = path.join(appDir, "forward-app")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	fs.move(binTmp, binPath)
	if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end

	local _, stdout, stderr = process.exec(binPath, {})
	test.equal(stdout and stdout:gsub("%s+$", ""), "forward=init", "binary output: " .. tostring(stderr))

	-- The lua-source bundle (`lde bundle`) is where the alias loop showed up.
	const bundle = app:bundle({}) ---@cast bundle string
	local chunk = load(bundle) ---@cast chunk -nil
	test.truthy(chunk, "bundle must compile")
	const realPrint = print
	print = function() end
	local ok, result = pcall(chunk)
	print = realPrint
	test.truthy(ok, tostring(result))
	test.equal(type(result) == "table" and result.from, "init", "lua bundle main module result")
end)

test.skipIf(hostTargetName() == nil)("compile: --target matching the host is a native build", function()
	local name = assert(hostTargetName())
	local dir = makeApp("target-native")

	local app = lde.Package.open(dir) ---@cast app -nil
	local binTmp = app:compile(name)
	local binPath = path.join(dir, "target-native")
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	fs.move(binTmp, binPath)
	if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end
	test.truthy(fs.exists(binPath), "compiled binary should exist")

	local code, stdout, stderr = process.exec(binPath, {})
	test.truthy(code == 0, "compiled binary failed: " .. tostring(stderr))
	test.includes(stdout or "", "target-native-ok")
end)

test.it("compile: unknown --target fails cleanly before building", function()
	local dir = makeApp("target-unknown")

	local app = lde.Package.open(dir) ---@cast app -nil
	local ok, err = pcall(function() app:compile("not-a-target") end)
	test.falsy(ok, "unknown target must fail")
	local msg = tostring(err)
	test.includes(msg, "Unknown compile target 'not-a-target'")
	test.includes(msg, "expected one of")
	test.includes(msg, "windows-x86-64")
end)

test.it("compile: cross --target flows the target into build scripts", function()
	local dir = makeApp("target-buildinfo")
	-- The build script records build.target and runs build:cc() (a query, so
	-- it works without a target sysroot). The compile itself may then fail or
	-- succeed depending on whether a toolchain for the target exists — only
	-- the recorded target info is asserted.
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
local out = build:cc({ "-dumpmachine" })
build:write("target-info.txt", build.target .. "\n" .. out)
]])

	local app = lde.Package.open(dir) ---@cast app -nil
	const crossName = crossTargetName()
	withFakeLdeHome("target-buildinfo", function()
		fakeDistCache(crossName)
		-- The compile may fail without a toolchain for the target — only the
		-- recorded target info, asserted below, is under test.
		pcall(function() app:compile(crossName) end)
	end)

	local info = assert(fs.read(path.join(dir, "target", "target-buildinfo", "target-info.txt")),
		"build script should have run under the cross target")
	local target = assert(sea.getTarget(crossName))
	-- build.target is the clang triple; build:cc() prefixed -target so the
	-- dumpmachine query reports the target's triple.
	local firstLine = assert(info:match("^([^\n]*)"))
	test.equal(firstLine, target.triple, "build.target should be the target triple")
	test.includes(info, target.triple)
end)

test.it("compile: switching --target rebuilds native deps for the new target", function()
	local dir = makeApp("target-switch")
	-- The build script stamps its output with build.target; switching --target
	-- must invalidate the build stamp so the script re-runs.
	fs.write(path.join(dir, "build.lua"), [[
local build = require("lde-build")
build:write("target-info.txt", build.target)
]])

	local app = lde.Package.open(dir) ---@cast app -nil
	const firstTarget = crossTargetName()
	withFakeLdeHome("target-switch-1", function()
		fakeDistCache(firstTarget)
		pcall(function() app:compile(firstTarget) end)
	end)
	const info1 = assert(fs.read(path.join(dir, "target", "target-switch", "target-info.txt")))

	local secondTarget
	for name, target in pairs(sea.targets) do
		if name ~= firstTarget and isPlainCrossTarget(target) then secondTarget = name break end
	end
	test.truthy(secondTarget, "need a second cross target") ---@cast secondTarget -nil
	withFakeLdeHome("target-switch-2", function()
		fakeDistCache(secondTarget)
		pcall(function() app:compile(secondTarget) end)
	end)
	local info2 = assert(fs.read(path.join(dir, "target", "target-switch", "target-info.txt")))

	test.falsy(info1 == info2, "build script must re-run when the target changes")
	test.equal(info2, assert(sea.getTarget(secondTarget)).triple,
		"second build should target " .. secondTarget)
end)

test.it("compile: cross target context selects the cross compiler and flags", function()
	const cross = assert(sea.getTarget(crossTargetName()))
	lde.global.setTarget(cross)

	local flag = lde.global.getTargetFlag()
	const ccCommand = lde.global.getCCCommand()
	local ok, cc = pcall(lde.global.getCCBin)

	lde.global.setTarget(nil)

	test.equal(flag, "--target=" .. cross.triple) ---@cast flag -nil
	test.truthy(ccCommand:find(flag, 1, true), "CC command should carry the -target flag")
	test.equal(lde.global.getTarget(), nil, "target context must be reset")

	-- getCCBin must resolve a clang for cross builds (unless SEA_CC is set to
	-- something else, or no clang exists — a machine with only gcc).
	if ok and not env.var("SEA_CC") then
		local _, out = process.exec(cc, { "--version" })
		test.truthy(out and out:find("clang", 1, true), "cross compiler should be clang, got: " .. tostring(cc))
	end
end)

test.it("compile: the bundle entry module follows the manifest bin", function()
	local dir = path.join(tmpBase, "bin-entry")
	fs.mkdir(dir)
	fs.mkdir(path.join(dir, "src"))
	fs.write(path.join(dir, "src", "init.lua"), 'return "init"')
	fs.write(path.join(dir, "src", "cli.lua"), 'return "cli"')
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "bin-entry",
		version = "0.1.0",
		bin = "cli.lua",
		dependencies = {}
	}))

	local app = lde.Package.open(dir) ---@cast app -nil
	app:build()

	-- The raw bundle names its entry for sea.compile (the C side calls that
	-- module with argv); the entry is the file `lde run` executes.
	local raw = app:bundle({ raw = true }) ---@cast raw { name: string, modules: { name: string, code: string }[] }
	test.equal(raw.name, "bin-entry.cli", "the entry module must be the bin file")

	---@type table<string, boolean>
	const names = {}
	for _, m in ipairs(raw.modules) do names[m.name] = true end
	test.truthy(names["bin-entry.cli"], "the bin module must be in the bundle")
	test.truthy(names["bin-entry"], "src/init.lua must still ship as the package module")
end)

test.it("compile: without bin the entry module is the package module", function()
	local dir = makeApp("bin-entry-default")

	local app = lde.Package.open(dir) ---@cast app -nil
	app:build()

	local raw = app:bundle({ raw = true }) ---@cast raw { name: string, modules: { name: string, code: string }[] }
	test.equal(raw.name, "bin-entry-default", "src/init.lua is the package module")
end)

test.it("compile: sea targets match the LuaJIT dist release assets", function()
	-- Each release target must resolve to the libluajit-* tarball that
	-- lde-org/luajit actually publishes (verified against the release assets).
	---@type table<string, string>
	const expectedDists = {
		["linux-x86-64"]    = "libluajit-linux-x86-64-gnu",
		["linux-aarch64"]   = "libluajit-linux-aarch64-gnu",
		["windows-x86-64"]  = "libluajit-windows-x86-64-gnu",
		["windows-aarch64"] = "libluajit-windows-aarch64-gnu",
		["macos-x86-64"]    = "libluajit-macos-x86-64",
		["macos-aarch64"]   = "libluajit-macos-aarch64",
		["freebsd-x86-64"]  = "libluajit-freebsd-x86-64",
		["freebsd-aarch64"] = "libluajit-freebsd-aarch64",
		["android-aarch64"] = "libluajit-linux-aarch64-android",
		["android-aarch64-apk"] = "libluajit-linux-aarch64-android",
		["android-x86-64"] = "libluajit-linux-x86-64-android",
		["android-x86-64-apk"] = "libluajit-linux-x86-64-android",
	}

	for name in pairs(sea.targets) do
		test.truthy(expectedDists[name] ~= nil, "no expected LuaJIT dist for target " .. name)
	end

	withFakeLdeHome("dist-names", function()
		local cacheDir = sea.getLuajitCacheDir()
		for name, distName in pairs(expectedDists) do
			-- Fake the cache so getLuajitPath returns the dir without downloading.
			local dir = path.join(cacheDir, distName, "include")
			fs.mkdirAll(dir)
			fs.write(path.join(dir, "lua.h"), "")

			local target = assert(sea.getTarget(name))
			local targetDir = sea.getLuajitPath("gcc", target)
			test.equal(targetDir, path.join(cacheDir, distName),
				"luajit dist for " .. name .. " must resolve inside the dist cache")
		end
	end)

	-- Unknown targets are rejected with the valid list.
	local _, err = sea.getTarget("x86_64-pc-linux-gnu")
	test.includes(tostring(err or ""), "expected one of")
end)

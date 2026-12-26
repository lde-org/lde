const test = require("lde-test")

const lde = require("lde-core")
const toolchain = require("lde-core.global.toolchain")
const dylibExports = require("lde-core.util.dylib-exports")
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
--- hosts and most dev machines don't install. iOS targets are left out too:
--- they only compile through Xcode's SDK on macOS (xcrun), which Linux CI
--- hosts do not have.
---@param target sea.Target
local function isPlainCrossTarget(target)
	return not target.android and not target.ios and target.libc ~= "android" and not sea.isHostTarget(target)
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
	local parts = { "libluajit", target.platform, target.arch }
	if target.libc then parts[#parts + 1] = target.libc end
	local distName = table.concat(parts, "-")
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
	toolchain.setTarget(cross)

	local flag = toolchain.getTargetFlag()
	const ccCommand = toolchain.getCCCommand()
	local ok, cc = pcall(toolchain.getCCBin)

	toolchain.setTarget(nil)

	test.equal(flag, "--target=" .. cross.triple) ---@cast flag -nil
	test.truthy(ccCommand:find(flag, 1, true), "CC command should carry the -target flag")
	test.equal(toolchain.getTarget(), nil, "target context must be reset")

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
	-- lde-org/luajit actually publishes (verified against the release assets),
	-- or lunajit/lunajit for the web.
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
		["android-aarch64-aab"] = "libluajit-linux-aarch64-android",
		["android-x86-64-aab"] = "libluajit-linux-x86-64-android",
		["ios-aarch64"] = "libluajit-ios-aarch64",
		["ios-aarch64-app"] = "libluajit-ios-aarch64",
		["ios-sim-aarch64"] = "libluajit-ios-simulator-aarch64",
		["ios-sim-aarch64-app"] = "libluajit-ios-simulator-aarch64",
		["ios-sim-x86-64"] = "libluajit-ios-simulator-x86-64",
		["ios-sim-x86-64-app"] = "libluajit-ios-simulator-x86-64",
		["web"] = "libluajit-web-wasm32-2",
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

test.it("compile: iOS targets carry the contract's platforms, triples, SDKs and app kinds", function()
	local expected = {
		["ios-aarch64"] = { platform = "ios", arch = "aarch64", triple = "arm64-apple-ios15.0", sdk = "iphoneos", kind = nil },
		["ios-aarch64-app"] = { platform = "ios", arch = "aarch64", triple = "arm64-apple-ios15.0", sdk = "iphoneos", kind = "app" },
		["ios-sim-aarch64"] = { platform = "ios-simulator", arch = "aarch64", triple = "arm64-apple-ios15.0-simulator", sdk = "iphonesimulator", kind = nil },
		["ios-sim-aarch64-app"] = { platform = "ios-simulator", arch = "aarch64", triple = "arm64-apple-ios15.0-simulator", sdk = "iphonesimulator", kind = "app" },
		["ios-sim-x86-64"] = { platform = "ios-simulator", arch = "x86-64", triple = "x86_64-apple-ios15.0-simulator", sdk = "iphonesimulator", kind = nil },
		["ios-sim-x86-64-app"] = { platform = "ios-simulator", arch = "x86-64", triple = "x86_64-apple-ios15.0-simulator", sdk = "iphonesimulator", kind = "app" },
	}
	for name, want in pairs(expected) do
		local target = assert(sea.getTarget(name))
		test.equal(target.platform, want.platform, name .. " platform")
		test.equal(target.arch, want.arch, name .. " arch")
		test.equal(target.triple, want.triple, name .. " triple")
		test.equal(sea.getIOSSdk(target), want.sdk, name .. " sdk")
		test.equal(target.kind, want.kind, name .. " kind")
		test.truthy(target.ios, name .. " must be flagged ios")
		test.equal(sea.isHostTarget(target), false, name .. " is never a host build")
	end
end)

test.skipIf(jit.os == "OSX")("compile: iOS targets fail clearly on a non-mac host", function()
	local dir = makeApp("ios-host")
	local app = lde.Package.open(dir) ---@cast app -nil
	local ok, err = pcall(function() app:compile("ios-aarch64-app") end)
	test.falsy(ok, "an iOS build must fail on a non-mac host")
	test.includes(tostring(err), "require macOS", tostring(err))
	test.includes(tostring(err), "ios-aarch64-app", "the error must name the target: " .. tostring(err))
end)

--- Move the compiled binary beside the package and make it executable.
---@param app lde.Package
---@param name string
---@return string
local function compileBeside(app, name)
	const binTmp = app:compile()
	local binPath = path.join(app:getDir(), name)
	if jit.os == "Windows" then binPath = binPath .. ".exe" end
	fs.move(binTmp, binPath)
	if jit.os ~= "Windows" then fs.chmod(binPath, tonumber("755", 8)) end
	return binPath
end

test.it("compile: a native C module is linked into the binary and nothing is extracted to tmp", function()
	const rockDir = path.join(tmpBase, "linkmod-rock")
	fs.mkdir(rockDir)
	fs.mkdir(path.join(rockDir, "csrc"))
	fs.write(path.join(rockDir, "csrc", "linkmod.c"), [[
#include <stddef.h>
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
extern void lua_pushinteger(lua_State *L, ptrdiff_t n);
extern void lua_createtable(lua_State *L, int narr, int nrec);
extern void lua_setfield(lua_State *L, int idx, const char *k);
extern void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n);
static int five(lua_State *L) { lua_pushinteger(L, 5); return 1; }
int luaopen_linkmod(lua_State *L) {
	lua_createtable(L, 0, 1);
	lua_pushcclosure(L, five, 0);
	lua_setfield(L, -2, "five");
	return 1;
}
]])
	fs.write(path.join(rockDir, "linkmod-1.0.0-1.rockspec"), [[
		package = "linkmod"
		version = "1.0.0-1"
		source = { url = "git://example.com/linkmod" }
		build = { type = "builtin", modules = { linkmod = "csrc/linkmod.c" } }
	]])

	const appDir = path.join(tmpBase, "linkmod-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"),
		'local m = require("linkmod"); print("five=" .. m.five())')
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "linkmod-app",
		version = "0.1.0",
		dependencies = { linkmod = { path = "../linkmod-rock" } },
	}))

	const app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()
	const binPath = compileBeside(app, "linkmod-app")

	-- An unwritable/nonexistent temp dir proves the module is not extracted there.
	const savedTmpdir = env.var("TMPDIR")
	env.set("TMPDIR", path.join(tmpBase, "does-not-exist", "tmp"))
	const code, stdout, stderr = process.exec(binPath, {})
	env.set("TMPDIR", savedTmpdir)

	test.truthy(code == 0, "binary failed: " .. tostring(stderr))
	test.includes(stdout or "", "five=5", "module output: " .. tostring(stdout))

	-- The old path embedded a file per library and its deterministic temp name.
	const binary = fs.read(binPath) or ""
	test.falsy(binary:find("lde-lib-linkmod", 1, true), "the module must not be embedded for extraction")
end)

test.it("compile: a build.lua FFI library is linked into the binary and ffi.load finds it", function()
	const depDir = path.join(tmpBase, "demolib")
	fs.mkdir(depDir)
	fs.mkdir(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "demo.c"), [[
int demo_double(int n) { return n * 2; }
]])
	fs.write(path.join(depDir, "build.lua"), [[
local build = require("lde-build")
local out = assert(os.getenv("LDE_OUTPUT_DIR"))
local ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
local args = { "-shared", "-O2", "-I", out, "-o", out .. "/libdemo." .. ext, out .. "/demo.c" }
if jit.os ~= "Windows" and jit.os ~= "OSX" then
	table.insert(args, 1, "-fPIC")
end
build:cc(args)
]])
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = "demolib", version = "0.1.0", dependencies = {},
	}))

	const appDir = path.join(tmpBase, "demolib-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), [[
local ffi = require("ffi")
ffi.cdef("int demo_double(int);")
local lib = ffi.load("libdemo")
print("double=" .. lib.demo_double(21))
print("image=" .. tostring(lib == ffi.C))
]])
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "demolib-app", version = "0.1.0",
		dependencies = { demolib = { path = "../demolib" } },
	}))

	const app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()
	const binPath = compileBeside(app, "demolib-app")

	const savedTmpdir = env.var("TMPDIR")
	env.set("TMPDIR", path.join(tmpBase, "does-not-exist", "tmp2"))
	const code, stdout, stderr = process.exec(binPath, {})
	env.set("TMPDIR", savedTmpdir)

	test.truthy(code == 0, "binary failed: " .. tostring(stderr))
	test.includes(stdout or "", "double=42", "ffi call: " .. tostring(stdout))
	test.includes(stdout or "", "image=true", "ffi.load must resolve to the process image")
end)

test.it("compile: a build.lua C module is registered for require and ffi.load", function()
	const depDir = path.join(tmpBase, "buildmod")
	fs.mkdir(depDir)
	fs.mkdir(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "buildmod.c"), [[
#include <stddef.h>
typedef struct lua_State lua_State;
typedef int (*lua_CFunction)(lua_State *L);
extern void lua_pushinteger(lua_State *L, ptrdiff_t n);
extern void lua_createtable(lua_State *L, int narr, int nrec);
extern void lua_setfield(lua_State *L, int idx, const char *k);
extern void lua_pushcclosure(lua_State *L, lua_CFunction fn, int n);
#ifdef _WIN32
#define BUILD_EXPORT __declspec(dllexport)
#else
#define BUILD_EXPORT
#endif
BUILD_EXPORT int buildmod_marker = 9;
static int seven(lua_State *L) { lua_pushinteger(L, 7); return 1; }
BUILD_EXPORT int luaopen_buildmod_bridge(lua_State *L) {
	lua_createtable(L, 0, 1);
	lua_pushcclosure(L, seven, 0);
	lua_setfield(L, -2, "seven");
	return 1;
}
]])
	fs.write(path.join(depDir, "build.lua"), [[
local build = require("lde-build")
local out = assert(os.getenv("LDE_OUTPUT_DIR"))
local ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
local args = { "-shared", "-O2", "-I", out, "-o", out .. "/bridge." .. ext, out .. "/buildmod.c" }
if jit.os ~= "Windows" and jit.os ~= "OSX" then
	table.insert(args, 1, "-fPIC")
end
build:cc(args)
]])
	fs.write(path.join(depDir, "lde.json"), json.encode({
		name = "buildmod", version = "0.1.0", dependencies = {},
	}))

	const appDir = path.join(tmpBase, "buildmod-app")
	fs.mkdir(appDir)
	fs.mkdir(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), [[
local m = require("buildmod.bridge")
print("seven=" .. m.seven())
local ffi = require("ffi")
ffi.cdef("extern int buildmod_marker;")
ffi.cdef("int luaopen_buildmod_bridge(void *L);")
local lib = ffi.load("buildmod.bridge")
print("image=" .. tostring(lib == ffi.C))
print("marker=" .. tostring(lib.buildmod_marker))
print("open=" .. tostring(tostring(lib.luaopen_buildmod_bridge):find("0x", 1, true) ~= nil))
]])
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "buildmod-app", version = "0.1.0",
		dependencies = { buildmod = { path = "../buildmod" } },
	}))

	const app = lde.Package.open(appDir) ---@cast app -nil
	app:build()
	app:installDependencies()
	const binPath = compileBeside(app, "buildmod-app")

	const savedTmpdir = env.var("TMPDIR")
	env.set("TMPDIR", path.join(tmpBase, "does-not-exist", "tmp4"))
	const code, stdout, stderr = process.exec(binPath, {})
	env.set("TMPDIR", savedTmpdir)

	test.truthy(code == 0, "binary failed: " .. tostring(stderr))
	const out = stdout or ""
	test.includes(out, "seven=7", "require must reach the static C module: " .. out)
	test.includes(out, "image=true", "ffi.load must resolve to the process image: " .. out)
	test.includes(out, "marker=9", "data exports must resolve through ffi.C: " .. out)
	test.includes(out, "open=true", "luaopen_* must be reachable through ffi.C: " .. out)
end)


--- Locate a system Lua shared library for the host-coexistence test. The
--- plain API of ELF liblua 5.4 is used (luaL_newstate and friends are real
--- functions; lua_pcall/tonumber are macros, so the test uses the real *x/*k
--- forms).
---@return string?
local function findHostLua()
	if jit.os ~= "Linux" then return nil end
	const candidates = {
		"/usr/lib64/liblua-5.4.so",
		"/lib64/liblua-5.4.so",
		"/usr/lib/liblua-5.4.so",
		"/usr/lib/x86_64-linux-gnu/liblua5.4.so.0",
		"/usr/lib/x86_64-linux-gnu/liblua5.4.so",
		"/usr/lib/aarch64-linux-gnu/liblua5.4.so.0",
	}
	for _, candidate in ipairs(candidates) do
		if fs.exists(candidate) then return candidate end
	end
	return nil
end

test.skipIf(findHostLua() == nil)("compile: the executable's LuaJIT and a host Lua coexist in one process", function()
	const hostLib = assert(findHostLua()) ---@cast hostLib -nil
	const dir = makeApp("hostlua-app")
	fs.write(path.join(dir, "src", "init.lua"), [[
local ffi = require("ffi")
-- lde's own runtime first: it must keep working while the host Lua is loaded.
local lua = require("lua-sys")
print("own=" .. tostring(lua.new():eval("1+2")))

ffi.cdef[==[
	typedef struct lua_State lua_State;
	lua_State* luaL_newstate(void);
	void luaL_openlibs(lua_State*);
	int luaL_loadstring(lua_State*, const char*);
	int lua_pcallk(lua_State* L, int nargs, int nresults, int errfunc, void* ctx, void* k);
	const char* lua_tolstring(lua_State*, int, size_t*);
	void lua_close(lua_State*);
]==]
local host = ffi.load(os.getenv("LDE_HOST_LUA"))
local L = host.luaL_newstate()
assert(L ~= nil, "host luaL_newstate")
host.luaL_openlibs(L)
assert(host.luaL_loadstring(L, "return 6*7") == 0, "host chunk must load")
assert(host.lua_pcallk(L, 0, 1, 0, nil, nil) == 0, "host chunk must run")
print("host=" .. ffi.string(host.lua_tolstring(L, -1, nil)))
host.lua_close(L)

print("own2=" .. tostring(lua.new():eval("20+22")))
]])
	-- The app needs lua-sys from the registry, like a real project that embeds
	-- it; the test tree has it installed for the repo's own packages.
	fs.write(path.join(dir, "lde.json"), json.encode({
		name = "hostlua-app",
		version = "0.1.0",
		dependencies = { ["lua-sys"] = { version = "^0.1.7" } },
	}))
	const app = lde.Package.open(dir) ---@cast app -nil
	app:build()
	app:installDependencies()
	const binPath = compileBeside(app, "hostlua-app")

	const savedTmpdir, savedHost = env.var("TMPDIR"), env.var("LDE_HOST_LUA")
	env.set("TMPDIR", path.join(tmpBase, "does-not-exist", "tmp3"))
	env.set("LDE_HOST_LUA", hostLib)
	const code, stdout, stderr = process.exec(binPath, {})
	env.set("TMPDIR", savedTmpdir)
	env.set("LDE_HOST_LUA", savedHost)

	test.truthy(code == 0, "binary failed: " .. tostring(stderr))
	const out = stdout or ""
	test.includes(out, "own=3", out)
	test.includes(out, "host=42", "host Lua must run its own chunk: " .. out)
	test.includes(out, "own2=42", "the executable's LuaJIT must still work: " .. out)

	-- The executable exports the registry entry point, not its Lua API.
	const exported, exportErr = dylibExports.exports(binPath)
	test.truthy(exported, "the compiled binary needs a readable export table: " .. tostring(exportErr))
	for name in pairs(exported or {}) do
		test.falsy(name:find("^lua_") or name:find("^luaL_"), "lua_* must not be exported: " .. name)
	end
	test.truthy(exported and exported.lde_sym ~= nil, "lde_sym must be exported")
end)

test.it("compile: sources of the same name in different folders are all linked", function()
	const rockDir = path.join(tmpBase, "samename-rock")
	const buildDir = path.join(tmpBase, "samename-build")
	for _, dir in ipairs({ path.join(rockDir, "csrc"), path.join(buildDir, "src") }) do
		fs.mkdirAll(path.join(dir, "one"))
		fs.mkdirAll(path.join(dir, "two"))
	end
	const module = [[
#include <stddef.h>
typedef struct lua_State lua_State;
extern void lua_pushinteger(lua_State *L, ptrdiff_t n);
extern int two_value(void);
int luaopen_samename(lua_State *L) { lua_pushinteger(L, two_value()); return 1; }
]]
	fs.write(path.join(rockDir, "csrc", "one", "part.c"), module)
	fs.write(path.join(rockDir, "csrc", "two", "part.c"), "int two_value(void) { return 7; }\n")
	fs.write(path.join(rockDir, "samename-1.0.0-1.rockspec"), [[
		package = "samename"
		version = "1.0.0-1"
		source = { url = "git://example.com/samename" }
		build = { type = "builtin", modules = { samename = { "csrc/one/part.c", "csrc/two/part.c" } } }
	]])

	fs.write(path.join(buildDir, "src", "one", "part.c"), "int part_two(void);\nint part_one(void) { return part_two() + 1; }\n")
	fs.write(path.join(buildDir, "src", "two", "part.c"), "int part_two(void) { return 8; }\n")
	fs.write(path.join(buildDir, "build.lua"), [[
local build = require("lde-build")
local out = assert(os.getenv("LDE_OUTPUT_DIR"))
local ext = jit.os == "Windows" and "dll" or (jit.os == "OSX" and "dylib" or "so")
local args = { "-shared", "-O2", "-o", out .. "/libpart." .. ext, out .. "/one/part.c", out .. "/two/part.c" }
if jit.os ~= "Windows" and jit.os ~= "OSX" then table.insert(args, 1, "-fPIC") end
build:cc(args)
]])
	fs.write(path.join(buildDir, "lde.json"), json.encode({ name = "samenamebuild", version = "0.1.0", dependencies = {} }))

	const appDir = path.join(tmpBase, "samename-app")
	fs.mkdirAll(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), [[
local ffi = require("ffi")
ffi.cdef("int part_one(void);")
print("rock=" .. require("samename"), "build=" .. ffi.load("libpart").part_one())
]])
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "samename-app", version = "0.1.0",
		dependencies = { samename = { path = "../samename-rock" }, samenamebuild = { path = "../samename-build" } },
	}))

	const app = assert(lde.Package.open(appDir))
	app:build()
	app:installDependencies()
	const _, stdout, stderr = process.exec(compileBeside(app, "samename-app"), {})
	test.includes(stdout or "", "rock=7", tostring(stderr))
	test.includes(stdout or "", "build=9", tostring(stderr))
end)

test.skipIf(jit.os == "Windows")("compile: a library built without build:cc is embedded, its source is not compiled again", function()
	const depDir = path.join(tmpBase, "shellbuilt")
	fs.mkdirAll(path.join(depDir, "src"))
	fs.write(path.join(depDir, "src", "libshell.c"), "int shell_flag(void) { return FLAG; }\n")
	fs.write(path.join(depDir, "build.lua"), [[
local build = require("lde-build")
local out = assert(os.getenv("LDE_OUTPUT_DIR"))
local name = jit.os == "OSX" and "libshell.dylib" or "libshell.so"
build:sh('cc -shared -fPIC -DFLAG=5 -o "' .. out .. "/" .. name .. '" "' .. out .. '/libshell.c"')
]])
	fs.write(path.join(depDir, "lde.json"), json.encode({ name = "shellbuilt", version = "0.1.0", dependencies = {} }))

	const appDir = path.join(tmpBase, "shellbuilt-app")
	fs.mkdirAll(path.join(appDir, "src"))
	fs.write(path.join(appDir, "src", "init.lua"), [[
local ffi = require("ffi")
ffi.cdef("int shell_flag(void);")
print("flag=" .. ffi.load("libshell").shell_flag())
]])
	fs.write(path.join(appDir, "lde.json"), json.encode({
		name = "shellbuilt-app", version = "0.1.0",
		dependencies = { shellbuilt = { path = "../shellbuilt" } },
	}))

	const app = assert(lde.Package.open(appDir))
	app:build()
	app:installDependencies()
	const _, stdout, stderr = process.exec(compileBeside(app, "shellbuilt-app"), {})
	test.includes(stdout or "", "flag=5", tostring(stderr))
end)

const test = require("lde-test")
const rocked = require("rocked")

local fs = require("fs")
local path = require("path")

-- Unique tmp base without pulling in the env package (rocked keeps its dep
-- surface small): os.tmpname() returns a path inside the system temp dir.
local tmpBase = path.dirname(os.tmpname())

const BUSTED_ROCKSPEC = [==[
local package_name = "busted"
local package_version = "2.3.0"
local rockspec_revision = "1"
local github_account_name = "lunarmodules"
local github_repo_name = package_name

package = package_name
version = package_version .. "-" .. rockspec_revision

source = {
  url = "git+https://github.com/" .. github_account_name .. "/" .. github_repo_name .. ".git"
}

if package_version == "scm" then
  source.branch = "master"
else
  source.tag = "v" .. package_version
end

description = {
  summary = 'Elegant Lua unit testing',
  detailed = [[
    An elegant, extensible, testing framework.
    Ships with a large amount of useful asserts,
    plus the ability to write your own. Output
    in pretty or plain terminal format, JSON,
    or TAP for CI integration. Great for TDD
    and unit, integration, and functional tests.
  ]],
  homepage = "https://lunarmodules.github.io/busted/",
  license = 'MIT <http://opensource.org/licenses/MIT>'
}

dependencies = {
  'lua >= 5.1',
  'lua_cliargs >= 3.0',
  'luasystem >= 0.2.0',
  'dkjson >= 2.1.0',
  'say >= 1.4-1',
  'luassert >= 1.9.0-1',
  'lua-term >= 0.1',
  'penlight >= 1.15.0',
  'mediator_lua >= 1.1.1',
}

build = {
  type = 'builtin',
  modules = {
    ['busted.core']                           = 'busted/core.lua',
    ['busted.context']                        = 'busted/context.lua',
    ['busted.environment']                    = 'busted/environment.lua',
    ['busted.compatibility']                  = 'busted/compatibility.lua',
    ['busted.options']                        = 'busted/options.lua',
    ['busted.done']                           = 'busted/done.lua',
    ['busted.runner']                         = 'busted/runner.lua',
    ['busted.status']                         = 'busted/status.lua',
    ['busted.utils']                          = 'busted/utils.lua',
    ['busted.block']                          = 'busted/block.lua',
    ['busted.execute']                        = 'busted/execute.lua',
    ['busted.init']                           = 'busted/init.lua',
    ['busted.luajit']                         = 'busted/luajit.lua',
    ['busted.fixtures']                       = 'busted/fixtures.lua',

    ['busted.modules.configuration_loader']   = 'busted/modules/configuration_loader.lua',
    ['busted.modules.luacov']                 = 'busted/modules/luacov.lua',
    ['busted.modules.standalone_loader']      = 'busted/modules/standalone_loader.lua',
    ['busted.modules.test_file_loader']       = 'busted/modules/test_file_loader.lua',
    ['busted.modules.output_handler_loader']  = 'busted/modules/output_handler_loader.lua',
    ['busted.modules.helper_loader']          = 'busted/modules/helper_loader.lua',
    ['busted.modules.filter_loader']          = 'busted/modules/filter_loader.lua',
    ['busted.modules.cli']                    = 'busted/modules/cli.lua',

    ['busted.modules.files.lua']              = 'busted/modules/files/lua.lua',
    ['busted.modules.files.moonscript']       = 'busted/modules/files/moonscript.lua',
    ['busted.modules.files.terra']            = 'busted/modules/files/terra.lua',
    ['busted.modules.files.fennel']           = 'busted/modules/files/fennel.lua',

    ['busted.outputHandlers.base']            = 'busted/outputHandlers/base.lua',
    ['busted.outputHandlers.utfTerminal']     = 'busted/outputHandlers/utfTerminal.lua',
    ['busted.outputHandlers.plainTerminal']   = 'busted/outputHandlers/plainTerminal.lua',
    ['busted.outputHandlers.TAP']             = 'busted/outputHandlers/TAP.lua',
    ['busted.outputHandlers.json']            = 'busted/outputHandlers/json.lua',
    ['busted.outputHandlers.junit']           = 'busted/outputHandlers/junit.lua',
    ['busted.outputHandlers.gtest']           = 'busted/outputHandlers/gtest.lua',
    ['busted.outputHandlers.sound']           = 'busted/outputHandlers/sound.lua',

    ['busted.languages.ar']                   = 'busted/languages/ar.lua',
    ['busted.languages.de']                   = 'busted/languages/de.lua',
    ['busted.languages.en']                   = 'busted/languages/en.lua',
    ['busted.languages.es']                   = 'busted/languages/es.lua',
    ['busted.languages.fr']                   = 'busted/languages/fr.lua',
    ['busted.languages.is']                   = 'busted/languages/is.lua',
    ['busted.languages.it']                   = 'busted/languages/it.lua',
    ['busted.languages.ja']                   = 'busted/languages/ja.lua',
    ['busted.languages.nl']                   = 'busted/languages/nl.lua',
    ['busted.languages.pt-BR']                = 'busted/languages/pt-BR.lua',
    ['busted.languages.ru']                   = 'busted/languages/ru.lua',
    ['busted.languages.th']                   = 'busted/languages/th.lua',
    ['busted.languages.ua']                   = 'busted/languages/ua.lua',
    ['busted.languages.zh']                   = 'busted/languages/zh.lua',
  },
  install = {
    bin = {
      ['busted'] = 'bin/busted'
    }
  }
}
]==]

test.it("should be able to parse busted's rockspec", function()
	local ok, parsed = rocked.parse(BUSTED_ROCKSPEC)
	if not ok then
		error("Failed to parse rockspec: " .. tostring(parsed))
	end ---@cast parsed rocked.raw.Output
	test.equal(parsed.package, "busted")
	test.equal(parsed.build.type, "builtin")
	test.truthy(parsed.dependencies, "rockspec must declare dependencies")
	test.equal(parsed.dependencies[2], "lua_cliargs >= 3.0")
end)

test.it("should be in a separate environment", function()
	local spec = [[
		print('i shouldnt be able to print')
	]]

	local ok, parsed = rocked.parse(spec)
	if ok then
		error("Expected rockspec to fail, but it succeeded")
	end ---@cast parsed string

	-- `_G` is empty, so `print` is not a function to call: the name is nil.
	test.notEqual(parsed:find("attempt to call global 'print'"), nil)
end)

test.it("sandbox exposes no globals at all", function()
	-- A rockspec runs with a completely empty environment: not even `type`, so
	-- there is no Lua-level API to reach and nothing a chunk can name to obtain
	-- one. Assignments still work — that is all a rockspec needs.
	local ok, parsed = rocked.parse([[
		local noted = tostring(1)
	]])
	if ok then
		error("Expected the empty rockspec to fail, but it parsed")
	end ---@cast parsed string
	test.notEqual(parsed:find("attempt to call global 'tostring'"), nil)
end)

test.it("string methods work, like under LuaRocks", function()
	-- The string metatable stays intact: real rockspecs compute versions with
	-- `("1.0"):gsub(...)`, and LuaRocks accepts them. Only the I/O and code-loading
	-- globals are stripped.
	local ok, parsed = rocked.parse([[
		package = "probe"
		version = ("1.0-1"):rep(1)
		build = { type = "builtin" }
	]])
	if not ok then
		error("Expected string method access to work: " .. tostring(parsed))
	end ---@cast parsed rocked.raw.Output
	test.equal(parsed.version, "1.0-1")
end)

test.it("string.format is still unreachable, like under LuaRocks", function()
	-- LuaRocks loads rockspecs with an empty environment too, so `string` is not a
	-- name a rockspec can use there either — parity means not adding it here.
	local ok, parsed = rocked.parse([[
		package = "probe"
		version = string.format("%d.0-1", 1)
	]])
	if ok then
		error("Expected the string global to be unreachable, but it parsed")
	end ---@cast parsed string
	test.notEqual(parsed:find("attempt to index global 'string'"), nil)
end)

test.it("sandbox accepts a data-only rockspec", function()
	-- The lockdown must not reject a rockspec that is what a rockspec is
	-- supposed to be: literals assigned to fields.
	local ok, parsed = rocked.parse([[
		package = "data-only"
		version = "1.0-1"
		source = { url = "https://example.com", tag = "v1.0.1" }
		description = { summary = "no code" }
		dependencies = { "lua >= 5.1" }
		build = {
			type = "builtin",
			modules = { ["data_only"] = "src/init.lua" },
		}
	]])
	if not ok then
		error("Expected a data-only rockspec to parse: " .. tostring(parsed))
	end ---@cast parsed rocked.raw.Output
	test.equal(parsed.package, "data-only")
	test.equal(parsed.source.tag, "v1.0.1")
	test.truthy(parsed.build.modules, "rockspec must declare modules")
	test.equal(parsed.build.modules["data_only"], "src/init.lua")
end)

test.it("shouldn't run for too long", function()
	-- The environment is empty but the chunk still runs, so the instruction
	-- budget remains the ceiling on how long a rockspec can hold the process.
	local spec = [[
		while true do end
	]]

	local ok, parsed = rocked.parse(spec)
	if ok then
		error("Expected rockspec to fail, but it succeeded")
	end ---@cast parsed string

	test.notEqual(parsed:find("Rockspec took too long to run"), nil)
end)

const ROCKSPEC_SOURCE = [[
package = "legit"
version = "1.0-1"
source = { url = "https://example.com" }
build = { type = "builtin" }
]]

test.it("refuses a precompiled rockspec", function()
	-- `load` accepts bytecode as readily as text and LuaJIT does not verify
	-- it, so a rockspec must never reach the loader as bytecode.
	const dumped = string.dump(assert(load(ROCKSPEC_SOURCE)))
	test.equal(dumped:sub(1, 3), "\27LJ")

	local ok, parsed = rocked.parse(dumped)
	if ok then
		error("Expected a bytecode rockspec to be refused, but it parsed")
	end ---@cast parsed string
	test.notEqual(parsed:find("must be Lua source, not precompiled bytecode"), nil)
end)

test.it("refuses a chunk that only looks like bytecode", function()
	-- The signature check is the first line of defence: it must not depend on
	-- the payload being loadable.
	local ok, parsed = rocked.parse("\27LJ\2not-a-real-chunk")
	if ok then
		error("Expected a forged bytecode header to be refused, but it parsed")
	end ---@cast parsed string
	test.notEqual(parsed:find("must be Lua source, not precompiled bytecode"), nil)
end)

test.it("still parses the same rockspec as source", function()
	-- Guard against the refusal above being too broad.
	local ok, parsed = rocked.parse(ROCKSPEC_SOURCE)
	if not ok then
		error("Expected source to parse: " .. tostring(parsed))
	end ---@cast parsed rocked.raw.Output
	test.equal(parsed.package, "legit")
	test.equal(parsed.version, "1.0-1")
end)

test.it("keeps the whole standard library out of reach", function()
	local ok, parsed = rocked.parse([[
		package = "probe"
		version = "1.0-1"
		source = { url = "u" }
		package.loaded = "anything"
	]])
	if ok then
		error("Expected `package` to be unavailable, but the rockspec parsed")
	end ---@cast parsed string
	test.notEqual(parsed:find("attempt to index global 'package'"), nil)
end)

test.it("backends still get require, rockspecs do not", function()
	-- Build backends are executable drivers installed as build dependencies, so
	-- they keep the minimal surface require() needs. This is the one place the
	-- guest has a module table, and it must not leak the standard library.
	local ok, err = rocked.runBackend("nonexistent-backend", { package = "x" })
	test.equal(ok, false)
	-- Reaching the require machinery at all is the point: the failure must be
	-- the missing module, not the sandbox refusing `require` itself.
	test.notEqual((err or ""):find("module 'luarocks.build.nonexistent%-backend' not found"), nil)
end)

test.it("polyfills are reachable from backends but not from rockspecs", function()
	-- The luarocks.* modules wrap host fs/path/process, so they exist for one
	-- purpose: letting a custom build backend run. A rockspec must not be able
	-- to obtain them.
	const luarocks = require("rocked.luarocks")
	const backendEnv = {}
	for _, name in ipairs(luarocks.backendEnv()) do backendEnv[name] = true end
	test.truthy(backendEnv["package"])
	test.truthy(backendEnv["require"])
	test.falsy(backendEnv["os"])
	test.falsy(backendEnv["io"])
	test.falsy(backendEnv["debug"])

	-- A rockspec has no `require` at all, so there is no path to them.
	for _, name in ipairs({ "luarocks.fs", "luarocks.dir", "luarocks.path" }) do
		local ok, err = rocked.parse(([[
			local m = require("%s")
			package = "leak"
			version = "1.0-1"
			source = { url = "u" }
		]]):format(name))
		test.falsy(ok, "a rockspec must not be able to require " .. name)
		test.notEqual((err --[[@as string]]):find("attempt to call global 'require'"), nil)
	end
end)

--
-- rocked.parseDependency
--

test.it("parseDependency splits name and constraint at whitespace", function()
	local name, version = rocked.parseDependency("luafilesystem >= 1.8.0")
	test.equal(name, "luafilesystem")
	test.equal(version, ">= 1.8.0")
end)

test.it("parseDependency keeps dots in the package name", function()
	-- rocks.nvim deps like "fidget.nvim >= 1.1.0": the '.' must stay in the
	-- name, not leak into the constraint (previously parsed as fidget + ".nvim >= 1.1.0")
	local name, version = rocked.parseDependency("fidget.nvim >= 1.1.0")
	test.equal(name, "fidget.nvim")
	test.equal(version, ">= 1.1.0")
end)

test.it("parseDependency returns nil version for unconstrained deps", function()
	local name, version = rocked.parseDependency("luafilesystem")
	test.equal(name, "luafilesystem")
	test.equal(version, nil)
end)

test.it("parseDependency handles dashed names and exact-version deps", function()
	local name, version = rocked.parseDependency("lua-cjson 2.1.0.6")
	test.equal(name, "lua-cjson")
	test.equal(version, "2.1.0.6")
end)

--
-- rockspec format 3.0
--

test.it("parse defaults missing build to builtin for rockspec format 3.0+", function()
	local ok, parsed = rocked.parse([[
rockspec_format = "3.0"
package = "luarocks"
version = "3.13.0-1"
source = { url = "git+https://github.com/luarocks/luarocks" }
]])
	if not ok then
		error("Expected format 3.0 rockspec without build to parse: " .. tostring(parsed))
	end ---@cast parsed rocked.raw.Output
	test.equal(parsed.build.type, "builtin")
end)

test.it("parse rejects missing build for rockspec formats older than 3.0", function()
	local ok, parsed = rocked.parse([[
rockspec_format = "2.0"
package = "oldpkg"
version = "1.0-1"
source = { url = "https://example.com" }
]])
	if ok then
		error("Expected old-format rockspec without build to fail")
	end ---@cast parsed string
	test.includes(parsed, "No build section found")
end)

--
-- custom build backends
--

const FAKE_BACKEND = [==[
local fs = require("luarocks.fs")
local dir = require("luarocks.dir")
local path = require("luarocks.path")
local cfg = require("luarocks.core.cfg")

local backend = {}
function backend.run(rockspec, no_install)
	assert(rockspec:type() == "rockspec", "rockspec:type()")
	assert(rockspec.name == "fake-rock", "rockspec.name")
	assert(cfg.lua_version == "5.1", "cfg.lua_version")
	assert(cfg.cache.luajit_version ~= nil, "cfg.cache.luajit_version")
	assert(cfg.is_platform("windows") == (cfg.external_lib_extension == "dll"), "cfg.is_platform")
	assert(fs.exists(rockspec.variables.LUA_INCDIR), "fs.exists")
	assert(path.lib_dir(rockspec.name, rockspec.version) == rockspec.variables.LUA_INCDIR, "path.lib_dir")
	local joined = dir.path("a", "b")
	assert(joined == "a/b" or joined:match("a[/\\]b"), "dir.path")
	return true
end
return backend
]==]

test.it("runBackend executes a custom backend in the sandbox", function()
	local base = path.join(tmpBase, "rocked-backend")
	fs.rmdir(base)
	fs.mkdirAll(path.join(base, "luarocks", "build"))
	fs.write(path.join(base, "luarocks", "build", "fake.lua"), FAKE_BACKEND)
	fs.write(path.join(base, "marker"), "x")

	local ok, err = rocked.runBackend("fake", {
		name = "fake-rock",
		version = "1.0-1",
		build = { type = "fake", modules = { "fake_mod" } },
		variables = { LUA_INCDIR = base },
	}, {
		packagePath = path.join(base, "?.lua") .. ";" .. path.join(base, "?", "init.lua"),
		libDir = base,
	})
	test.truthy(ok, err)
end)

test.it("runBackend surfaces backend errors", function()
	local base = path.join(tmpBase, "rocked-backend-fail")
	fs.rmdir(base)
	fs.mkdirAll(path.join(base, "luarocks", "build"))
	fs.write(path.join(base, "luarocks", "build", "failing.lua"), [[
		local backend = {}
		function backend.run(rockspec, no_install)
			error("boom")
		end
		return backend
	]])

	local ok, err = rocked.runBackend("failing", {
		name = "x",
		build = { type = "failing" },
	}, {
		packagePath = path.join(base, "?.lua") .. ";" .. path.join(base, "?", "init.lua"),
	})
	test.falsy(ok)
	test.truthy(err, "expected a backend error")
	test.includes(err, "boom")
end)

test.it("runBackend rejects a missing backend module", function()
	local ok, err = rocked.runBackend("does-not-exist", {
		name = "x",
		build = { type = "does-not-exist" },
	}, {
		packagePath = path.join(tmpBase, "rocked-nowhere", "?.lua"),
	})
	test.falsy(ok)
	test.truthy(err and err:find("luarocks.build.does-not-exist", 1, true))
end)

test.it("runBackend honors permissions callbacks", function()
	local base = path.join(tmpBase, "rocked-perms")
	fs.rmdir(base)
	fs.mkdirAll(path.join(base, "luarocks", "build"))
	fs.write(path.join(base, "luarocks", "build", "perm.lua"), [[
		local fs = require("luarocks.fs")
		local backend = {}
		function backend.run(rockspec, no_install)
			return fs.execute("echo hi > " .. rockspec.variables.OUT)
		end
		return backend
	]])

	local function rockspec()
		return {
			name = "x",
			version = "1.0-1",
			build = { type = "perm" },
			variables = { OUT = path.join(base, "out.txt") },
		}
	end
	const opts = {
		packagePath = path.join(base, "?.lua") .. ";" .. path.join(base, "?", "init.lua"),
	}

	-- Denied: the callback is consulted and the command never runs.
	local consulted = false
	local ok, _ = rocked.runBackend("perm", rockspec(), {
		permissions = {
			execute = function(cmd)
				consulted = true
				return false
			end,
		},
		packagePath = opts.packagePath,
	})
	test.falsy(ok)
	test.truthy(consulted, "execute permission callback should be consulted")
	test.equal(fs.exists(path.join(base, "out.txt")), false)

	-- Allowed: default (no permissions table) and explicit allow both run.
	local ok2, err2 = rocked.runBackend("perm", rockspec(), opts)
	test.truthy(ok2, err2)
	local ok3, err3 = rocked.runBackend("perm", rockspec(), {
		permissions = { execute = || -> true },
		packagePath = opts.packagePath,
	})
	test.truthy(ok3, err3)
end)

test.it("runBackend exercises the extended polyfill surface", function()
	local base = path.join(tmpBase, "rocked-surface")
	fs.rmdir(base)
	fs.mkdirAll(path.join(base, "luarocks", "build"))
	fs.write(path.join(base, "luarocks", "build", "surface.lua"), [[
		local fs = require("luarocks.fs")
		local dir = require("luarocks.dir")
		local path = require("luarocks.path")
		local cfg = require("luarocks.core.cfg")
		local util = require("luarocks.util")

		local backend = {}
		function backend.run(rockspec, no_install)
			local cwd = fs.current_dir()
			assert(type(cwd) == "string" and cwd ~= "", "current_dir")

			local abs = fs.absolute_name("rel.txt")
			assert(abs:match("rel%.txt$") ~= nil, "absolute_name")
			assert(abs:match("^/") ~= nil or abs:match("^%a:[/\\]"), "absolute_name is absolute")

			assert(type(fs.is_dir(cwd)) == "boolean", "is_dir")
			assert(type(fs.delete(cwd .. "/definitely-missing")) == "boolean", "delete")

			local listed = fs.list_dir(cwd)
			assert(type(listed) == "table", "list_dir returns a table")

			local found = fs.find(cwd)
			assert(type(found) == "table", "find returns a table")

			local tmp = fs.make_temp_dir("rocked-surface-tmp")
			assert(type(tmp) == "string" and fs.is_dir(tmp), "make_temp_dir")
			fs.delete(tmp)

			assert(type(dir.normalize("a//b")) == "string", "dir.normalize")
			assert(type(dir.absolute_name("x")) == "string", "dir.absolute_name")
			assert(type(path.install_dir(rockspec.name, rockspec.version)) == "string", "install_dir")
			assert(type(cfg.lib_extension) == "string", "lib_extension")

			return true
		end
		return backend
	]])

	-- base must exist with at least one file for find() to list
	fs.write(path.join(base, "marker.txt"), "x")

	local ok, err = rocked.runBackend("surface", {
		name = "x",
		version = "1.0-1",
		build = { type = "surface" },
	}, {
		cwd = base,
		libDir = base,
		packagePath = path.join(base, "?.lua") .. ";" .. path.join(base, "?", "init.lua"),
	})
	test.truthy(ok, err)
end)

--
-- rocked.gitDependency
--

test.it("gitDependency detects git+https URLs", function()
	test.equal(rocked.gitDependency("git+https://github.com/lde-org/path"), "git+https://github.com/lde-org/path")
	test.equal(rocked.gitDependency("git+https://github.com/lde-org/path.git"), "git+https://github.com/lde-org/path.git")
end)

test.it("gitDependency detects git:// and .git URLs", function()
	test.equal(rocked.gitDependency("git://github.com/lde-org/path"), "git://github.com/lde-org/path")
	test.equal(rocked.gitDependency("https://github.com/lde-org/path.git"), "https://github.com/lde-org/path.git")
end)

test.it("gitDependency returns nil for rock deps", function()
	test.falsy(rocked.gitDependency("luafilesystem >= 1.8.0"))
	test.falsy(rocked.gitDependency("lua >= 5.1"))
	test.falsy(rocked.gitDependency("some-rock 1.0-1"))
end)

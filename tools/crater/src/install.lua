--- Two ways to install a rock and to use it: lde, and LuaRocks with a LuaJIT that is not ours.
const fs = require("fs")
const harness = require("harness")
const jail = require("harness.jail")
const json = require("json")
const path = require("path")

const probe = require("crater.probe")

const INSTALL_SECONDS, RUN_SECONDS = 900, 20

const LUAROCKS_CONFIG = [[
lua_version = "5.1"
lua_interpreter = "luajit"
variables = { LUA = "/usr/bin/luajit", LUA_DIR = "/usr", LUA_BINDIR = "/usr/bin", LUA_LIBDIR = "/usr/lib64" }
]]

--- One with C code, which works everywhere.
const CONTROL = "lpeg"

---@class crater.Place
---@field root string # All that can be written to.
---@field dir string # Of this rock.
---@field lde string
---@field sysroot string?

---@interface crater.Way
---@field install fun(place: crater.Place, name: string): harness.Result
---@field load fun(place: crater.Place, module: string): harness.Result
---@field help fun(place: crater.Place, name: string, program: string): harness.Result

---@param place crater.Place
---@param program string
---@param args string[]
---@param cwd string
---@param seconds number
---@param variables table<string, string>?
---@return harness.Result
local function run(place, program, args, cwd, seconds, variables)
	const all = { NO_COLOR = "1", LDE_TRUST = "1", LUAROCKS_CONFIG = path.join(place.root, "luarocks.lua") } ---@type table<string, string>
	for name, value in pairs(variables or {}) do all[name] = value end
	const wrapped, words = jail.wrap({
		dir = place.root, sysroot = place.sysroot, programs = { lde = place.lde },
		variables = all,
	}, program, args)
	return harness.exec(wrapped, words, { cwd = cwd, seconds = seconds })
end

---@param place crater.Place
---@return string project
---@return string tree
local function getDirs(place) return path.join(place.dir, "project"), path.join(place.dir, "rocks") end

const install = {}

---@param place crater.Place
function install.create(place)
	const project, tree = getDirs(place)
	fs.rmdir(place.dir)
	fs.mkdirAll(path.join(project, "src"))
	fs.mkdirAll(tree)
	assert(fs.write(path.join(project, "src", "init.lua"), "return {}\n"))
	assert(fs.write(path.join(place.dir, "probe.lua"), probe))
end

---@type crater.Way
install.lde = {
	---@param place crater.Place
	---@param name string
	install = function(place, name)
		const project = getDirs(place)
		assert(fs.write(path.join(project, "lde.json"), json.encode({
			name = "crater-project", version = "0.1.0", dependencies = { [name] = { luarocks = name } },
		})))
		return run(place, "lde", { "sync" }, project, INSTALL_SECONDS)
	end,
	---@param place crater.Place
	---@param module string
	load = function(place, module)
		return run(place, "lde", { "run", path.join(place.dir, "probe.lua"), "--", module }, (getDirs(place)), RUN_SECONDS)
	end,
	---@param place crater.Place
	---@param name string
	help = function(place, name)
		return run(place, "lde", { "x", "rocks:" .. name, "--help" }, (getDirs(place)), INSTALL_SECONDS)
	end,
}

---@type crater.Way
install.luarocks = {
	---@param place crater.Place
	---@param name string
	install = function(place, name)
		const project, tree = getDirs(place)
		-- Some rocks put links into it.
		const headers = path.join(place.dir, "headers")
		assert(fs.copy(path.join(place.root, "headers"), headers))
		-- A build backend is a rock, too. LuaRocks only finds it if it looks into the tree.
		return run(place, "luarocks", { "--lua-version=5.1", "--tree", tree, "install", name, "LUA_INCDIR=" .. headers }, project, INSTALL_SECONDS,
			{ LUA_PATH = tree .. "/share/lua/5.1/?.lua;" .. tree .. "/share/lua/5.1/?/init.lua;;",
				LUA_CPATH = tree .. "/lib/lua/5.1/?.so;" .. tree .. "/lib64/lua/5.1/?.so;;" })
	end,
	---@param place crater.Place
	---@param module string
	load = function(place, module)
		const project, tree = getDirs(place)
		-- Not what the system has: it is not there with lde either.
		const code = ("package.path=%q package.cpath=%q"):format(
			tree .. "/share/lua/5.1/?.lua;" .. tree .. "/share/lua/5.1/?/init.lua;", tree .. "/lib/lua/5.1/?.so;" .. tree .. "/lib64/lua/5.1/?.so;")
		return run(place, "luajit", { "-e", code, path.join(place.dir, "probe.lua"), module }, project, RUN_SECONDS)
	end,
	---@param place crater.Place
	---@param _ string
	---@param program string
	help = function(place, _, program)
		const project, tree = getDirs(place)
		return run(place, path.join(tree, "bin", program), { "--help" }, project, RUN_SECONDS)
	end,
}

--- Gets what all rocks share: the headers of LuaJIT, which lde downloads, and the list of LuaRocks. All would write that
--- to the same file at the same time, and read half of it. If one of the two cannot install a simple rock here, then it
--- says nothing that it fails with others.
---@param place crater.Place
function install.prepare(place)
	const home = path.join(place.root, "home")
	fs.mkdirAll(home)
	install.create(place)
	const own = install.lde.install(place, CONTROL)
	if own.code ~= 0 then error("lde cannot install " .. CONTROL .. ":\n" .. own.errors, 0) end

	local headers ---@type string?
	const luajit = path.join(home, ".lde", "luajit")
	for file in fs.scan(luajit, "**/lua.h") do headers = path.dirname(path.join(luajit, file)) end
	assert(fs.copy(assert(headers, "lde has no headers of LuaJIT"), path.join(place.root, "headers")))
	assert(fs.write(path.join(place.root, "luarocks.lua"), LUAROCKS_CONFIG))
	const other = install.luarocks.install(place, CONTROL)
	const isLoaded = other.code == 0 and install.luarocks.load(place, CONTROL).code == 0
	if not isLoaded then error("LuaRocks cannot install " .. CONTROL .. ", so there is nothing to compare with:\n" .. other.errors, 0) end
	fs.rmdir(place.dir)
end

---@alias crater.FileTree table<string, string | crater.FileTree>

--- The names to `require` for files. Both `a.lua` and `a/init.lua` are `a`.
---@param files crater.FileTree
---@param prefix string
---@param found table<string, true>
local function addModules(files, prefix, found)
	for name, entry in pairs(files) do
		if type(entry) == "table" then
			addModules(entry, prefix .. name .. ".", found)
		elseif name == "init.lua" and prefix ~= "" then
			found[prefix:sub(1, -2)] = true
		elseif name:find("%.lua$") or name:find("%.so$") then
			found[prefix .. name:gsub("%.%w+$", "")] = true
		end
	end
end

---@param set table<string, unknown>
---@return string[]
local function sorted(set)
	const list = {} ---@type string[]
	for name in pairs(set) do list[#list + 1] = name end
	table.sort(list)
	return list
end

---@class crater.Description
---@field version string
---@field modules string[]
---@field programs string[]

--- What LuaRocks says that it has installed for the rock itself.
---@param place crater.Place
---@param name string
---@return crater.Description?
function install.describe(place, name)
	const _, tree = getDirs(place)
	const dir = path.join(tree, "lib", "luarocks", "rocks-5.1", name:lower())
	const entries = fs.isdir(dir) and fs.readdir(dir)
	const entry = entries and entries()
	if not entry then return nil end

	const scope = {} ---@type { rock_manifest: { lua: crater.FileTree?, lib: crater.FileTree?, bin: crater.FileTree? }? }
	const chunk = loadstring(fs.read(path.join(dir, entry.name, "rock_manifest")) or "")
	if chunk then setfenv(chunk, scope --[[@as table<string, unknown>]])() end
	const manifest = scope.rock_manifest or {}
	const modules = {} ---@type table<string, true>
	addModules(manifest.lua or {}, "", modules)
	addModules(manifest.lib or {}, "", modules)
	return { version = entry.name, modules = sorted(modules), programs = sorted(manifest.bin or {}) }
end

--- Which version lde has chosen, from its lockfile.
---@param place crater.Place
---@param name string
---@return string?
function install.getLdeVersion(place, name)
	const lock = json.decode(fs.read(path.join((getDirs(place)), "lde.lock")) or "{}"):unpack() --[[@as { dependencies: table<string, { archive: string?, rockspec: string? }>? }]]
	const entry = lock.dependencies?.[name]
	for _, url in ipairs({ entry?.rockspec or "", entry?.archive or "" }) do
		const version = url:match("%-([^-/]+%-%d+)%.rockspec$") or url:match("%-([^-/]+%-%d+)%.src%.rock$")
		if version then return version end
	end
	return nil
end

return install

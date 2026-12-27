--- Lets LuaRocks build a rock, for backends which use the inside of it. It has a tree for that, where also the rocks
--- before this one are: their headers are looked for there. What it has installed is then copied to the other modules.
const fs = require("fs")
const path = require("path")

const context = require("lde-core.build.rock.context")
const execute = require("lde-core.build.rock.execute")
const files = require("lde-core.build.rock.files")

const CONFIG = [[
lua_version = "5.1"
lua_interpreter = "lua"
variables = {
%s}
]]

--- Only what does not depend on where LuaRocks installs to.
const VARIABLES = {
	"LUA", "LUA_BINDIR", "LUA_LIBDIR", "CC", "LD", "CFLAGS", "LIBFLAG", "MAKE",
}

---@param rockContext lde.build.RockContext
---@param tree string
---@return string? config
---@return string? err
local function writeConfig(rockContext, tree)
	-- One of the hooks puts links to headers into this one, so it cannot be the one of all projects.
	const headers = path.join(tree, "include")
	if not fs.exists(headers) then
		fs.mkdirAll(headers)
		const source = path.join(rockContext.luajitDir, "include")
		if not fs.copy(source, headers) then
			fs.rmdir(headers)
			return nil, "Cannot copy the headers of LuaJIT from " .. source
		end
	end
	const lines = { ("\tLUA_INCDIR = %q,\n"):format(headers) } ---@type string[]
	for _, name in ipairs(VARIABLES) do
		const value = rockContext.variables[name]
		if value then lines[#lines + 1] = ("\t%s = %q,\n"):format(name, value) end
	end
	const file = path.join(tree, "config.lua")
	fs.write(file, CONFIG:format(table.concat(lines)))
	return file
end

---@alias lde.build.InstalledFiles { [string]: string | lde.build.InstalledFiles }

--- The list of LuaRocks: a table for each directory, and the checksum of each file.
---@param dir string
---@return table<string, lde.build.InstalledFiles>?
local function readManifest(dir)
	const text = fs.read(path.join(dir, "rock_manifest"))
	const chunk = text and loadstring(text, "=rock_manifest")
	if not chunk then return nil end
	const found = {} ---@type { rock_manifest: table<string, lde.build.InstalledFiles>? }
	setfenv(chunk, found --[[@as table<string, unknown>]])
	return pcall(chunk) and found.rock_manifest or nil
end

---@param rockContext lde.build.RockContext
---@param listed lde.build.InstalledFiles
---@param from string
---@param prefix string? # The directory in there.
---@return string? err
local function install(rockContext, listed, from, prefix)
	for name, entry in pairs(listed) do
		const place = prefix and path.join(prefix, name) or name
		if type(entry) == "table" then
			const err = install(rockContext, entry, from, place)
			if err then return err end
		elseif not files.installModule(rockContext, path.join(from, place), place) then
			return "Failed to install " .. place
		end
	end
	return nil
end

---@type lde.build.RockBackend
return {
	---@param rockContext lde.build.RockContext
	run = function(rockContext)
		const spec, modulesDir = rockContext.rock.spec, rockContext.modulesDir
		const name, version = spec.package or "", spec.version or ""
		const program = path.join(modulesDir, "luarocks", "luarocks")
		const lde = rockContext.shims
		if not lde then return nil, "The build backend '" .. rockContext.rock.buildType .. "' does not work on this system" end
		if not fs.exists(program) then return nil, "LuaRocks is missing, and the build backend needs it" end

		const tree = path.join(modulesDir, ".luarocks")
		const variables = context.getEnvironment(rockContext)
		const config, configError = writeConfig(rockContext, tree)
		if not config then return nil, configError end
		variables.LUAROCKS_CONFIG = config
		variables.LUA_PATH = path.join(modulesDir, "?.lua") .. ";" .. path.join(modulesDir, "?", "init.lua")
		variables.LUA_CPATH = path.join(modulesDir, "?.so")
		const rockspec = name .. "-" .. version .. ".rockspec"
		fs.write(path.join(rockContext.dir, rockspec), rockContext.rock.text)
		const err = execute(rockContext, lde.interpreter,
			{ program, "--lua-version=5.1", "--tree=" .. tree, "make", "--deps-mode=none", "--no-doc", rockspec }, variables, { what = "run the build backend '" .. rockContext.rock.buildType .. "'", writable = { tree } })
		if err then return nil, "LuaRocks failed: " .. err end

		const manifest = readManifest(path.join(tree, "lib", "luarocks", "rocks-5.1", name:lower(), version))
		if not manifest then return nil, "LuaRocks has installed nothing" end
		const installError = install(rockContext, manifest.lua or {}, path.join(tree, "share", "lua", "5.1"))
			or install(rockContext, manifest.lib or {}, path.join(tree, "lib", "lua", "5.1"))
		return installError == nil, installError
	end,
}

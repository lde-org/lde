--- Any other backend is a module that a rock brings: `luarocks.build.<type>` of the rock `luarocks-build-<type>`,
--- which is in `build_dependencies`. It has all of Lua, so it runs in a process of its own, `lde __rock-backend`.
const fs = require("fs")
const path = require("path")
const deflate = require("deflate-sys")
const rocked = require("rocked")

const applyPlatforms = require("lde-core.package.rock.platforms")
const download = require("lde-core.fetch.download")
const environment = require("lde-core.build.environment")
const execute = require("lde-core.build.rock.execute")
const getEnvironment = require("lde-core.build.rock.context").getEnvironment
const json = require("lde-core.base.json")
const programs = require("lde-core.build.rock.programs")
const unpackArchive = require("lde-core.fetch.unpack")

---@class lde.build.BackendRequest
---@field type string
---@field text string # Of the rockspec.
---@field variables table<string, string>
---@field dir string
---@field modulesDir string

---@param dir string
---@param ... string
---@return string
local function getSearchPath(dir, ...)
	const places = {} ---@type string[]
	for index, place in ipairs({ ... }) do places[index] = path.join(dir, place) end
	return table.concat(places, ";")
end

---@param archive string
---@param dir string
---@return boolean? isDone
---@return string? err
local function unpackFile(archive, dir)
	const content = fs.read(archive)
	if not content then return nil, "cannot read " .. archive end
	return unpackArchive(content, dir, false)
end

--- One file, not an archive.
---@param file string
---@param target string
---@return boolean? isDone
---@return string? err
local function gunzip(file, target)
	const content = fs.read(file)
	if not content or content:sub(1, 2) ~= "\31\139" or #content < 18 then return nil, file .. " is not compressed" end
	-- It ends with its size.
	const one, two, three, four = content:byte(-4, -1)
	const isRead, text = pcall(deflate.gzipDecompress, content, (one or 0) + (two or 0) * 2 ^ 8 + (three or 0) * 2 ^ 16 + (four or 0) * 2 ^ 24)
	if not isRead or type(text) ~= "string" then return nil, "cannot unpack " .. file .. ": " .. tostring(text) end
	if not fs.write(target, text) then return nil, "cannot write " .. target end
	return true
end

---@param request lde.build.BackendRequest
---@return boolean? isDone
---@return string? err
local function run(request)
	const isRead, spec = rocked.parse(request.text)
	if not isRead or type(spec) ~= "table" then return nil, tostring(spec) end
	applyPlatforms(spec)
	const variables, messages = request.variables, {} ---@type table<string, string>, string[]
	-- LuaRocks has none for C++, and those which need one ask for it here.
	variables.CXX = os.getenv("CXX") or "g++"
	variables.CXXFLAGS = os.getenv("CXXFLAGS") or variables.CFLAGS
	variables.SCRIPTS_DIR = programs.getDir(request.modulesDir)
	-- LuaRocks knows a rock by this name.
	const rockspec = { name = (spec.package or ""):lower(), variables = variables } ---@type table<string, unknown>
	for name, value in pairs(spec --[[@as unknown]] --[[@as table<string, unknown>]]) do rockspec[name] = value end
	const isDone, err = rocked.runBackend(request.type, rockspec, {
		cwd = request.dir,
		libDir = variables.LIBDIR,
		variables = variables,
		tree = path.join(request.modulesDir, ".tree"),
		modulesDir = request.modulesDir,
		download = download.file,
		unpack = unpackFile,
		gunzip = gunzip,
		onMessage = function(message) messages[#messages + 1] = message end,
		-- It is the only thing that happens in its process, and may have a lot to do.
		instructionLimit = 1e12,
		memoryLimit = 0,
		packagePath = getSearchPath(request.modulesDir, "?.lua", path.join("?", "init.lua")),
		cpath = getSearchPath(request.modulesDir, "?.so", "?.dll", "?.dylib"),
	})
	if isDone then return true end
	messages[#messages + 1] = tostring(err)
	return nil, table.concat(messages, "\n")
end

---@type lde.build.RockBackend
const custom = {
	---@param context lde.build.RockContext
	run = function(context)
		const request = {
			type = context.rock.buildType, text = context.rock.text, variables = context.variables, dir = context.dir, modulesDir = context.modulesDir,
		} ---@type lde.build.BackendRequest
		const launcher, what = context.launcher, "run the build backend '" .. context.rock.buildType .. "'"
		const executable = launcher.executable
		if executable then
			const file = path.join(launcher:getTemporaryDir(), "request.json")
			assert(fs.write(file, json.encode(request)))
			const err = execute(context, executable, { "__rock-backend", file }, getEnvironment(context), { what = what, writable = { context.includeDir } })
			return err == nil, err and "Build error: " .. err
		end

		launcher:prepare({ what = what, variables = {} })
		local reason ---@type string?
		const isDone, result = environment.run(getEnvironment(context), context.dir, function()
			const isBuilt, err = run(request)
			reason = err
			return isBuilt == true
		end)
		if not isDone then return nil, "Build error: " .. tostring(result) end
		if not result then return nil, "Build error: " .. (reason or "unknown error") end
		return true
	end,
}

--- The process for it.
---@param file string
function custom.main(file)
	const request = json.read(file) --[[@as unknown]] --[[@as lde.build.BackendRequest?]]
	if not request then error("lde __rock-backend needs a request", 0) end
	const isDone, err = run(request)
	if isDone then return end
	io.stderr:write(err or "unknown error", "\n")
	os.exit(1)
end

return custom

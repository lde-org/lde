--- `lde x` compiles what lde has downloaded, once, and runs that from then on: it starts faster than loading each
--- module. A package anywhere else may be changed at any time, so it runs from its source.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const util = require("util")

const dirs = require("lde-core.home.dirs")
const runPackage = require("lde-core.run.package")
const ldeVersion = require("lde-core.base.version")

const compiled = {}

--- The commit of a checkout, read from its files, as starting git takes longer.
---@param dir string
---@return string?
local function readCommit(dir)
	const gitDir = path.join(dir, ".git")
	const head = fs.read(path.join(gitDir, "HEAD"))
	if not head then
		const parent = path.dirname(dir)
		return parent ~= dir and parent ~= "" and readCommit(parent) or nil
	end
	const ref = head:match("^ref:%s*(%S+)")
	if not ref then return head:match("^%x+") end
	const commit = fs.read(path.join(gitDir, ref))
	if commit then return commit:match("^%x+") end
	for packed, name in (fs.read(path.join(gitDir, "packed-refs")) or ""):gmatch("(%x+) ([^\n]+)") do
		if name == ref then return packed end
	end
	return nil
end

--- The name has everything in it on which the executable depends. The directory of a rock or an archive has the
--- version in its name.
---@param pkg lde.Package
---@return string
local function executableOf(pkg)
	const dir, name = pkg:getDir(), pkg:getName()
	-- Two builds of lde may have the same version, while somebody works on it.
	const lde = fs.stat(env.execPath() or "")
	const build = lde and ("%s-%s"):format(tostring(lde.size), tostring(lde.modifyTime)) or ""
	const key = table.concat({ dir, name, readCommit(dir) or "", ldeVersion, build, jit.version, jit.os, jit.arch }, "\0")
	return path.join(dirs.getCacheDir(), "x", util.hash(key), name .. (jit.os == "Windows" and ".exe" or ""))
end

---@param pkg lde.Package
---@return string? file # Nothing if it cannot be compiled.
local function compile(pkg)
	const file = executableOf(pkg)
	if fs.exists(file) then return file end
	const isDone, built = pcall(require("lde-core.compile"), pkg)
	if not isDone then return nil end

	-- Moved into place at the end, as another lde may do the same at this moment.
	const staged = file .. ".tmp" .. require("util.system").uniqueSuffix()
	fs.mkdirAll(path.dirname(file))
	if not fs.move(built, staged) then return nil end
	if jit.os ~= "Windows" then
		fs.chmod(staged, 0x1ed)
	end
	if fs.move(staged, file) then return file end
	fs.delete(staged)
	return nil
end

--- Runs the package and ends lde with its exit code. Returns if it has to run from its source.
---@param pkg lde.Package
---@param args string[]
---@param cwd string
---@param project lde.Package? # The one it is used in: it finds its modules, too.
function compiled.run(pkg, args, cwd, project)
	-- Many rocks look for files beside their own, which are not in a program.
	if pkg.rock then return end
	const owned = path.normalize(dirs.getDir()) .. path.separator
	if path.normalize(pkg:getDir()):sub(1, #owned) ~= owned then return end
	const executable = compile(pkg)
	const variables = {} ---@type table<string, string>
	if project then
		const luaPath, luaCPath = runPackage.getLuaPaths(project)
		variables.LUA_PATH, variables.LUA_CPATH = luaPath .. ";", luaCPath .. ";"
	end
	const child = executable and process.spawn(executable, args, { cwd = cwd, env = variables, stdout = "inherit", stderr = "inherit" })
	if child then os.exit(child:wait() or 1) end
end

return compiled

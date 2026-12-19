--[[
	`lde x` of a package that lives in lde's own directory (a git checkout lde cloned, a registry
	archive, a rock, an installed tool) runs it as an executable `lde compile` made: compiled on
	the first run, kept in lde's cache under a key for exactly that package, lde and platform, and
	run directly after that, which skips loading every module from source on each start. A package
	anywhere else is source someone is editing and runs from source, as does one that cannot be
	compiled.
]]

const fs = require("fs")
const path = require("path")
const process = require("process")
const util = require("util")

const lde = require("lde-core")

local compiled = {}

--- The commit a checkout is at, read from its git directory rather than by running git.
---@param dir string
---@return string?
local function gitHead(dir)
	local current = dir
	while true do
		const gitDir = path.join(current, ".git")
		const head = fs.read(path.join(gitDir, "HEAD"))
		if head then
			const ref = head:match("^ref:%s*(%S+)")
			if not ref then return head:match("^(%x+)") end
			const loose = fs.read(path.join(gitDir, ref))
			if loose then return loose:match("^(%x+)") end
			const packed = fs.read(path.join(gitDir, "packed-refs")) or ""
			for sha, name in packed:gmatch("(%x+) ([^\n]+)") do
				if name == ref then return sha end
			end
			return nil
		end
		const parent = path.dirname(current)
		if parent == current or parent == "" then return nil end
		current = parent
	end
end

--- Where the executable for this package lives. A checkout is keyed by its commit, an archive or
--- a rock by its directory, which lde names after the version it holds.
---@param pkg lde.Package
---@return string
local function executablePath(pkg)
	const dir = pkg:getDir()
	const ok, version = pcall(require, "lde.version")
	const key = table.concat({
		dir,
		pkg:getName(),
		gitHead(dir) or "",
		ok and tostring(version) or "",
		jit.version, jit.os, jit.arch,
	}, "\0")
	const name = jit.os == "Windows" and (pkg:getName() .. ".exe") or pkg:getName()
	return path.join(lde.global.getCacheDir(), "x", util.hash(key), name)
end

--- Compile `pkg` into the cache unless it is there already. Nil when it cannot be compiled.
---@param pkg lde.Package
---@return string?
local function ensure(pkg)
	const target = executablePath(pkg)
	if fs.exists(target) then return target end
	const ok, built = pcall(pkg.compile, pkg)
	if not ok or type(built) ~= "string" then return nil end
	fs.mkdirAll(path.dirname(target))
	-- Staged beside the destination so the last step is a same-device rename: two runs that
	-- compile at once each leave a whole executable, never half of one.
	const staged = target .. ".tmp" .. tostring(os.time()) .. tostring(math.random(1e9))
	if not fs.move(built, staged) then return nil end
	if jit.os ~= "Windows" then ---@cast fs fs.raw.posix
		fs.chmod(staged, tonumber("755", 8))
	end
	if not fs.move(staged, target) then
		fs.delete(staged)
		return nil
	end
	return target
end

--- Whether `pkg` is one lde fetched and keeps, rather than a directory the user works in.
---@param pkg lde.Package
---@return boolean
function compiled.applies(pkg)
	const owned = path.normalize(lde.global.getDir()) .. path.separator
	const dir = path.normalize(pkg:getDir())
	return dir:sub(1, #owned) == owned
end

--- Run `pkg` as its cached executable with `scriptArgs` from `cwd`, and exit with its status.
--- Returns false, without running anything, when the package cannot be compiled.
---@param pkg lde.Package
---@param scriptArgs string[]
---@param cwd string
---@return boolean
function compiled.run(pkg, scriptArgs, cwd)
	const executable = ensure(pkg)
	if not executable then return false end
	const child = process.spawn(executable, scriptArgs, { cwd = cwd, stdout = "inherit", stderr = "inherit" })
	if not child then return false end
	os.exit(child:wait() or 1)
end

return compiled

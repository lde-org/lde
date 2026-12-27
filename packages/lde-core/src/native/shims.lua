--- Compilers for the build systems of others. The program that runs a module of Lua gives it the functions of Lua by a
--- small library which has to be linked in, and no makefile knows about that. So what is called `gcc` in there is a script
--- which adds it whenever a library is linked.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")
const uniqueSuffix = require("util.system").uniqueSuffix

const apple = require("lde-core.native.apple")
const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const cache = require("lde-core.fetch.cache")
const shell = require("lde-core.native.shell")
const toolchain = require("lde-core.native.toolchain")

const NAMES = { "cc", "gcc", "clang", "c++", "g++", "clang++" }

const APPLE_NAMES = { gcc = "clang", ["g++"] = "clang++" } ---@type table<string, string>

--- `lde compile` wants to know what is in a library, see `build/rock/links.lua`.
const COMPILER = [[#!%s
for argument in "$@"; do
	case "$argument" in
		-shared|-bundle|-dynamiclib)
			"%s" "$@" "%s"%s || exit $?
			[ -z "$LDE_LINKS" ] || printf '%%s\n' "$0" "$PWD" "$@" > "$LDE_LINKS/$$"
			exit 0 ;;
	esac
done
exec "%s" "$@"
]]

const INTERPRETER = [[#!%s
LDE_LUA="$0" exec "%s" --lua "$@"
]]

---@class lde.Shims
---@field dir string
---@field compiler string # As a command, with its flag. It has no path, as LuaRocks gives none: `dir` has to be in PATH.
---@field interpreter string

const shims = {}

---@param name string
---@return string?
local function find(name)
	if path.isAbsolute(name) then return fs.isfile(name) and name or nil end
	for dir in apple.getSearchPath():gmatch("[^:]+") do
		const file = path.join(dir, name)
		if fs.isfile(file) then return file end
	end
	return nil
end

--- Not for Windows: there is no such shell, and the rockspecs name the library themselves.
---@param luajitDir string
---@param chosen string # The compiler.
---@return lde.Shims?
function shims.get(luajitDir, chosen)
	if jit.os == "Windows" or luajitDir == "" then return nil end
	const stub = path.join(luajitDir, "lib", "liblde_stub.a")
	-- A rock may bring a function of a newer Lua itself. The first one is taken.
	const flags = jit.os == "OSX" and "" or " -Wl,--allow-multiple-definition"
	const sh = shell.getShellPath()
	const files = { lua = INTERPRETER:format(sh, env.execPath() or "lde") } ---@type table<string, string>
	files.luajit = files.lua
	for _, name in ipairs({ chosen, unpack(NAMES) }) do
		-- There, gcc is another name for clang, and only a stub.
		const program = jit.os == "OSX" and apple.getSdk() and APPLE_NAMES[name] and find(APPLE_NAMES[name]) or find(name)
		if program then files[path.basename(name)] = COMPILER:format(sh, program, stub, flags, program) end
	end

	const all = {} ---@type string[]
	for name, text in pairs(files) do all[#all + 1] = name .. "\n" .. text end
	table.sort(all)
	const dir = path.join(dirs.getCacheDir(), "shims-" .. util.hash(table.concat(all, "\n")))
	if not cache.isComplete(dir) then
		const staged = dir .. ".tmp" .. uniqueSuffix()
		for name, text in pairs(files) do
			cache.write(path.join(staged, name), text)
			fs.chmod(path.join(staged, name), tonumber("755", 8) or 0)
		end
		if not cache.publish(staged, dir) then errors.raise("Failed to write " .. dir) end
	end
	const flag = toolchain.getTargetFlag()
	return { dir = dir, compiler = path.basename(chosen) .. (flag and " " .. flag or ""), interpreter = path.join(dir, "lua") }
end

return shims

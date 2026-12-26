--- The options which do not belong to one command.
const options = {}

--- Valid with every command, before or after its name.
---@type lde.CommandOption[]
options.everywhere = {
	{ name = "--help", text = "Show help" },
	{ name = "--version", text = "Show the lde version" },
	{ name = "-v", text = "Show the lde version (alias for --version)" },
	{ name = "--cwd", value = "dir", kind = "directory", text = "Change working directory before running" },
	{ name = "-C", value = "dir", kind = "directory", text = "Change working directory (alias for --cwd)" },
	{ name = "--tree", value = "dir", kind = "directory", text = "Use <dir> as the global lde directory" },
	{ name = "--trust", text = "Let all build scripts run compilers and commands, without asking" },
	{ name = "--verbose", text = "Stream full build/install output (default: compact progress + summary)" },
}

---@type lde.CommandOption[]
options.withoutCommand = {
	{ name = "--lua", text = "Run the lde binary as a plain Lua interpreter" },
	{ name = "-e", value = "code", text = "Run a Lua expression in the project context" },
	{ name = "--setup", text = "Set up PATH and install helper binaries" },
	{ name = "--update-path", text = "Add lde's directories to PATH" },
	{ name = "--ensure-mingw", text = "Install the MinGW toolchain (Windows)" },
}

---@class lde.GlobalOptions
---@field luaArgs string[]? # What comes after --lua, which is not for lde.
---@field cwd string?
---@field tree string?
---@field code string? # Of -e.
---@field isVerbose boolean
---@field isTrusting boolean
---@field wantsVersion boolean
---@field wantsHelp boolean
---@field wantsSetup boolean
---@field wantsMingw boolean

const HAS_VALUE = { ["--cwd"] = true, ["-C"] = true, ["--tree"] = true, ["--git"] = true, ["--path"] = true } ---@type table<string, true>

--- What `lde x` also takes after the name, as long as nothing else was there: the programs which older versions have
--- installed are started like that.
const AFTER_NAME = { ["--tree"] = true, ["--git"] = true, ["--path"] = true, ["--offline"] = true } ---@type table<string, true>

--- `lde x <name>` runs a program, and what comes after the name is for that: `lde x luacheck --help` asks luacheck.
---@param words string[]
---@return string[] own
---@return string[] foreign
function options.split(words)
	local index, hasCommand = 1, false
	while index <= #words do
		const word = assert(words[index])
		if word:sub(1, 1) == "-" then
			if HAS_VALUE[word] then index += 1 end
		elseif hasCommand then
			while AFTER_NAME[words[index + 1] or ""] do index += HAS_VALUE[words[index + 1] or ""] and 2 or 1 end
			return { unpack(words, 1, index) }, { unpack(words, index + 1) }
		elseif word == "x" then
			hasCommand = true
		else
			break
		end
		index += 1
	end
	return words, {}
end

--- Takes them out of the arguments. The rest is a command and what belongs to it.
---@param args clap.Args
---@return lde.GlobalOptions
function options.take(args)
	const isLua, luaAt = args:flag("lua")
	const luaArgs = isLua and args:drain((luaAt or 0) + 1) or nil
	const taken = {
		luaArgs = luaArgs,
		isVerbose = args:flag("verbose"),
		isTrusting = args:flag("trust"),
		cwd = args:option("cwd") or args:short("C"),
		tree = args:option("tree"),
	}
	-- Only as the first one: `lde add` and `lde upgrade` have a --version of their own.
	const isVersion = args:peek() == "--version" or args:peek() == "-v"
	if isVersion then args:pop() end
	taken.wantsVersion = isVersion and args:count() == 0
	taken.code = args:short("e")
	taken.wantsHelp = args:flag("help")
	const hasSetup, hasUpdatePath = args:flag("setup"), args:flag("update-path")
	taken.wantsSetup = hasSetup or hasUpdatePath
	taken.wantsMingw = args:flag("ensure-mingw")
	return taken
end

---@param dir string
local function changeDirectory(dir)
	const env = require("env")
	const errors = require("lde-core.base.error")
	const path = require("path")
	const here = env.cwd()
	if not here and not path.isAbsolute(dir) then options.requireDirectory() end
	const resolved = here and path.resolve(here, dir) or path.normalize(dir)
	if not require("fs").isdir(resolved) then errors.raise("Directory does not exist: " .. resolved) end
	if not env.chdir(resolved) then errors.raise("Failed to change directory: " .. resolved) end
end

--- Raises an error if the shell is in a directory which was deleted.
function options.requireDirectory()
	if require("env").cwd() then return end
	require("lde-core.base.error").raise("Current working directory no longer exists (it may have been deleted); "
		.. "use an absolute path with -C or cd to an existing directory")
end

---@param taken lde.GlobalOptions
function options.apply(taken)
	if taken.cwd then changeDirectory(taken.cwd) end
	if taken.tree then
		const dirs = require("lde-core.home.dirs")
		dirs.setDir(taken.tree)
		dirs.createAll()
	end
	if taken.isTrusting then require("lde-core.base.consent").isTrustingAll = true end
	-- The environment variable is how a build worker knows.
	if taken.isVerbose or os.getenv("LDE_VERBOSE") == "1" then require("lde-core.base.verbosity").isVerbose = true end
end

return options

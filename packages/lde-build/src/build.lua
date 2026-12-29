--- What a build.lua gets from `require("lde-build")`. It runs outside of the state of the build script: see `guest`.
const fs = require("fs")
const path = require("path")

const compiler = require("lde-build.compiler")
const launch = require("lde-build.launch")
const Files = require("lde-build.files")
const Places = require("lde-build.places")

const LIBRARY_EXTENSIONS = jit.os == "Windows" and { "dll" } or jit.os == "OSX" and { "so", "dylib" } or { "so" }

--- Made by lde-core. This only adds to it.
---@class lde.build.Capture
---@field append fun(self: lde.build.Capture, ...: string?)

--- What the lde.json of the package says.
---@class lde.build.Manifest
---@field name string
---@field version string
---@field description string?
---@field license string?
---@field authors string[] # Empty if there are none.

---@alias lde.build.wrap fun(program: string, args: string[]): string, string[], table<string, string>

---@class lde.build.Options
---@field manifest lde.build.Manifest
---@field outDir string
---@field compiler string
---@field target string # What clang calls the platform that is built for.
---@field targetFlag string? # Tells it to the compiler, if this is another platform.
---@field isWindows boolean # Whether Windows is what is built for.
---@field captureLog lde.build.Capture? # Gets what commands print, instead of the terminal.
---@field features string[]
---@field dependencies table<string, string> # Their output directories, by alias.
---@field getLuajitDir fun(): string
---@field getMake fun(): string # Raises an error if there is none.
---@field ensureWasm (fun(): string)? # For WebAssembly: installs its compiler and returns the linker.
---@field packageDir string # The source of the package.
---@field request fun(action: "cc" | "sh" | "lua") # Ends the build if the user did not allow it.
---@field getVariable fun(name: string): string? # Of the environment, as far as the package may see it.
---@field getCommit fun(): string? # The commit the source is at.
---@field luaProgram string? # Runs a file with `--lua`.
---@field modulesDir string # Has the dependencies, by alias.
---@field usage lde.build.Usage # Gets what the script uses.
---@field wrap lde.build.wrap? # Locks in the programs which are started.
---@field store lde.build.ObjectStore? # Has objects of earlier builds.
---@field variables table<string, string>? # For these programs, if they are not locked in.

---@class lde.build.Instance: lde.build.Files
---@field cacheDir string # Kept when the output directory is cleared for the next build, and never part of a bundle.
---@field packageDir string # The source of the package, to read.
---@field gccBin string
---@field manifest lde.build.Manifest
---@field target string # What clang calls the platform that is built for.
---@field features table<string, boolean>
---@field private options lde.build.Options
const Instance = setmetatable({}, Files)
Instance.__index = Instance

---@param options lde.build.Options
---@return lde.build.Instance
function Instance.new(options)
	const features = {} ---@type table<string, boolean>
	for _, feature in ipairs(options.features) do features[feature] = true end
	-- A name with a dot in target/ is ignored by everything that looks for modules.
	const cacheDir = "../.lde-cache/" .. path.basename(options.outDir)
	const cache = path.normalize(path.join(options.outDir, cacheDir))
	fs.mkdirAll(cache)
	const readable = { options.packageDir }
	for _, dir in pairs(options.dependencies) do readable[#readable + 1] = dir end
	return setmetatable({
		outDir = options.outDir,
		places = Places.new({ options.outDir, cache }, readable),
		usage = options.usage,
		cacheDir = cacheDir,
		packageDir = options.packageDir,
		gccBin = options.compiler,
		manifest = options.manifest,
		target = options.target,
		features = features,
		options = options,
	}, Instance)
end

---@param name string
---@return boolean
function Instance:feature(name)
	return self.features[name] == true
end

--- The output directory of a dependency, which is always built before.
---@param alias string
---@return string
function Instance:dependency(alias)
	const options = self.options
	const dir = options.dependencies[alias]
	if not dir then
		error("lde-build: '" .. tostring(alias) .. "' is not a dependency of " .. options.manifest.name, 0)
	end ---@cast dir -nil
	return dir
end

--- A variable of the environment, if the package may see it.
---@param name string
---@return string?
function Instance:env(name) return self.options.getVariable(name) end

--- The commit of the source, if it is in a git repository.
---@return string?
function Instance:commit() return self.options.getCommit() end

--- Runs a command of the shell in the output directory. The user has to allow that.
---@param command string
---@return string stdout
function Instance:sh(command)
	const options = self.options
	options.request("sh")
	options.usage:everything()
	const isWindows = jit.os == "Windows"
	-- It would wait for its own pipe without an end. See `lde-core.sandbox.windows`.
	if isWindows and options.wrap and command:lower():find("ninja", 1, true) then
		error("ninja does not work in the sandbox of Windows. With cmake, use -G \"MinGW Makefiles\"", 0)
	end
	return self:start(command, isWindows and "cmd" or "sh", { isWindows and "/c" or "-c", command })
end

--- Runs make in the output directory: the one of the system, or on Windows the one which comes with lde. The user has to
--- allow that like a command.
---@param args string[]?
---@return string stdout
function Instance:make(args)
	const options = self.options
	const make = options.getMake()
	options.usage:everything()
	return self:start("make " .. table.concat(args or {}, " "), make, args or {})
end

--- Runs a Lua program of the package in the output directory, with all of Lua. It can require the dependencies. That is
--- a program like any other, so the user has to allow it like a command.
---@param file string # In the output directory.
---@param ... string
---@return string stdout
function Instance:lua(file, ...)
	const options = self.options
	options.request("lua")
	options.usage:everything()
	const program = options.luaProgram or error("build:lua is not possible here", 0) ---@cast program -nil
	const modules = path.join(options.modulesDir, "?.lua") .. ";" .. path.join(options.modulesDir, "?", "init.lua")
	local native = "" -- For the modules of C, and the libraries which are loaded through package.cpath.
	for _, extension in ipairs(LIBRARY_EXTENSIONS) do native ..= path.join(options.modulesDir, "?." .. extension) .. ";" end
	return self:start("lua " .. file, program, { "--lua", "-e", ("package.path, package.cpath = %q, %q"):format(modules, native), self.places:toRead(file), ... })
end

---@private
---@param title string
---@param program string
---@param args string[]
---@return string stdout
function Instance:start(title, program, args)
	const options = self.options
	const code, stdout, stderr = launch.exec(options, program, args,
		{ cwd = self.outDir, unsafe = true, stdout = "pipe", stderr = "pipe" })
	const capture = options.captureLog
	if capture then
		capture:append("$ " .. title .. "\n", stdout, stderr)
	else
		io.stderr:write(stdout or "", stderr or "")
	end
	if code ~= 0 then error("failed to execute " .. title) end
	return stdout or ""
end

--- Runs the C compiler in the output directory. The user has to allow that.
---@param args string[]
---@return string stdout
---@return string stderr
function Instance:cc(args)
	self.options.request("cc")
	const isDone, stdout, stderr = compiler.run(self.options, args)
	const capture = self.options.captureLog
	if capture then capture:append(stdout, stderr) end
	if not isDone then error("cc failed: " .. stderr .. stdout, 0) end
	return stdout, stderr
end

return Instance

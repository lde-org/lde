--- What a build.lua gets from `require("lde-build")`. It runs outside of the state of the build script: see `guest`.
const path = require("path")
const process = require("process")

const compiler = require("lde-build.compiler")
const Files = require("lde-build.files")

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
---@field ensureWasm (fun(): string)? # For WebAssembly: installs its compiler and returns the linker.

---@class lde.build.Instance: lde.build.Files
---@field cacheDir string # Kept when the output directory is cleared for the next build, and never part of a bundle.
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
	return setmetatable({
		outDir = options.outDir,
		-- A name with a dot in target/ is ignored by everything that looks for modules.
		cacheDir = "../.lde-cache/" .. path.basename(options.outDir),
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

--- Runs a command of the shell in the output directory.
---@param command string
function Instance:sh(command)
	const capture = self.options.captureLog
	const stream = capture and "pipe" or "inherit"
	const isWindows = jit.os == "Windows"
	const code, stdout, stderr = process.exec(isWindows and "cmd" or "sh", { isWindows and "/c" or "-c", command },
		{ cwd = self.outDir, unsafe = true, stdout = stream, stderr = stream })
	if capture then capture:append("$ " .. command .. "\n", stdout, stderr) end
	if code ~= 0 then error("failed to execute " .. command) end
end

--- Runs the C compiler in the output directory.
---@param args string[]
---@return string stdout
---@return string stderr
function Instance:cc(args)
	const isDone, stdout, stderr = compiler.run(self.options, args)
	const capture = self.options.captureLog
	if capture then capture:append(stdout, stderr) end
	if not isDone then error("cc failed: " .. stderr .. stdout, 0) end
	return stdout, stderr
end

return Instance

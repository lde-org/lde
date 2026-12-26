const format = require("tui.format")
const fs = require("fs")
const path = require("path")

const builder = require("lde-core.native.builder")
const compile = require("lde-core.compile")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const project = require("lde.util.project")
const recordTimings = require("lde.util.timings-report")
const targetNames = require("lde.util.targets")

const HOST_PLATFORMS = { Windows = "windows", OSX = "macos", BSD = "freebsd" } ---@type table<string, string>
const PROGRAM_EXTENSIONS = { windows = ".exe" } ---@type table<string, string>
const LIBRARY_EXTENSIONS = { windows = ".dll", macos = ".dylib" } ---@type table<string, string>

--- Which of the results are a directory.
const DIRECTORIES = { app = true, web = true } ---@type table<string, true>

---@param name string
---@param isShared boolean
---@return sea.Target
local function findTarget(name, isShared)
	const target, err = require("sea").getTarget(name)
	if not target then errors.raise(err) end ---@cast target -nil
	if isShared and target.kind == "app" then
		errors.raise("Cannot build a shared library for " .. name .. ": iOS forbids loading code at run time")
	elseif isShared and target.kind == "web" then
		errors.raise("Cannot build a shared library for the web")
	end
	return target
end

---@param pkg lde.Package
---@param target sea.Target?
---@return string
local function defaultFile(pkg, target)
	const file = path.join(pkg:getDir(), pkg:getName())
	const kind = target?.kind
	if kind == "apk" or kind == "aab" or kind == "app" then return file .. "." .. kind end
	return target and not builder.get():isHostTarget(target) and file .. "-" .. target.name or file
end

---@param file string
---@param target sea.Target?
---@param isShared boolean
---@return string
local function withExtension(file, target, isShared)
	const platform = target?.platform or HOST_PLATFORMS[jit.os] or "linux"
	const extension = isShared and (LIBRARY_EXTENSIONS[platform] or ".so") or PROGRAM_EXTENSIONS[platform] or ""
	return file:sub(-#extension) == extension and file or file .. extension
end

--- The directory of a web app is replaced, and its name may well be that of one with something else in it.
---@param dir string
local function checkWebOutput(dir)
	if not fs.exists(dir) or fs.exists(path.join(dir, "app.wasm")) then return end
	const entries = fs.readdir(dir)
	if entries and not entries() then return end
	errors.raise(dir .. " exists and is not a web app. Delete it, or choose another --outfile")
end

---@param file string
local function delete(file)
	if fs.isdir(file) then fs.rmdir(file) else fs.delete(file) end
end

--- Puts the result in its place. It is next to it first, as a program that runs cannot be written to, but its
--- file can be replaced.
---@param built string
---@param file string
---@param isDirectory boolean
local function moveInto(built, file, isDirectory)
	const staged = file .. ".tmp"
	if isDirectory then
		fs.mkdirAll(path.dirname(file))
		delete(staged)
	end
	local isMoved, err = fs.move(built, staged)
	if isMoved then
		-- Unlike a file, a directory is not replaced by a rename.
		if isDirectory then delete(file) end
		isMoved, err = fs.move(staged, file)
	end
	if not isMoved then
		delete(staged)
		errors.raise("Failed to move executable: " .. (err or "unknown error"))
	end
end

---@param args clap.Args
local function run(args)
	const isJson = args:flag("json")
	const hasTimings = args:flag("timings") or isJson
	const chosenFile, targetName, isShared = args:option("outfile"), args:option("target"), args:flag("shared")
	-- What is wrong with the options is said before anything is built.
	const target = targetName and findTarget(targetName, isShared) or nil
	const pkg = project.open()
	const file = withExtension(chosenFile or defaultFile(pkg, target), target, isShared)
	if target?.kind == "web" then checkWebOutput(file) end

	const writeTimings = hasTimings and recordTimings(pkg, "compile", isJson) or nil
	const isDirectory = target?.kind ~= nil and DIRECTORIES[target.kind] == true
	moveInto(compile(pkg, targetName, { shared = isShared }), file, isDirectory)
	if writeTimings then writeTimings() end

	const label = "Compiled " .. console.path(file)
	if isDirectory then return console.success(label) end
	if jit.os ~= "Windows" then ---@cast fs fs.raw.posix
		const isArchive = target?.kind == "apk" or target?.kind == "aab"
		fs.chmod(file, tonumber(isArchive and "644" or "755", 8))
	end
	console.success(label, format.bytes(tonumber(fs.stat(file)?.size) or 0))
end

---@type lde.Command
return {
	name = "compile",
	usage = "lde compile [--outfile <path>] [--target <target>] [--shared] [--timings [--json]]",
	summary = "Make an executable, an app or a web page",
	description = "Compile the current project into a single executable, or a shared library with --shared.",
	options = {
		{ name = "--outfile", value = "path", kind = "file", text = "Output path (defaults to ./<project-name>)" },
		{ name = "--shared", text = "Build a shared library (.so/.dll/.dylib) exporting the project's ---@export functions" },
		{
			name = "--target", value = "target", choices = targetNames(),
			text = "Cross-compile for a release target (" .. table.concat(targetNames(), ", ") .. "); defaults to the host",
		},
		{ name = "--timings", text = "Write a build timings HTML report to target/timings.html" },
		{ name = "--json", text = "With --timings: write the report as JSON (target/timings.json) instead of HTML" },
	},
	run = run,
}

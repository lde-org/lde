const format = require("tui.format")
const fs = require("fs")
const path = require("path")

const bundle = require("lde-core.bundle")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const project = require("lde.util.project")

--- What makes an app instead of a Lua file, by the kind of the target.
const APPS = {
	apk = "an Android app is made by `lde compile`, use android-aarch64 or android-x86-64",
	aab = "an Android app is made by `lde compile`, use android-aarch64 or android-x86-64",
	app = "an iOS app bundle is made by `lde compile`, use ios-aarch64-app, ios-sim-aarch64-app or ios-sim-x86-64-app",
	web = "a web app is made by `lde compile --target web`",
} ---@type table<string, string>

--- A wrong target is an error before anything is built.
---@param name string
local function checkTarget(name)
	const target, err = require("sea").getTarget(name)
	if not target then errors.raise(err) end ---@cast target -nil
	const reason = target.kind and APPS[target.kind]
	if reason then errors.raise("Cannot bundle for " .. name .. ": " .. reason) end
end

---@param args clap.Args
local function run(args)
	const outFile, targetName = args:option("outfile"), args:option("target")
	if targetName then checkTarget(targetName) end

	const pkg = project.open()
	-- For another machine, `bundle` builds the dependencies, as it knows what for.
	if not targetName then project.prepare(pkg) end

	const name = pkg:getName() .. (targetName and "-" .. targetName or "") .. ".lua"
	const file = outFile or path.join(pkg:getDir(), name)
	const isBytecode = args:flag("bytecode")
	const content = targetName and bundle.makeFor(pkg, targetName, isBytecode) or bundle.make(pkg, isBytecode)
	if not fs.write(file, content) then
		const dir = path.dirname(file)
		const isMissing = dir ~= "" and not fs.isdir(dir)
		errors.raise("Cannot write the bundle to " .. file
			.. (isMissing and ": the folder " .. dir .. " does not exist" or ""))
	end
	console.success("Bundled " .. console.path(file), format.bytes(#content))
end

---@type lde.Command
return {
	name = "bundle",
	usage = "lde bundle [--outfile <path>] [--target <target>] [--bytecode]",
	summary = "Make one Lua file",
	description = "Bundle the current project into a single Lua file.",
	options = {
		{
			name = "--outfile", value = "path", kind = "file",
			text = "Output path (defaults to ./<name>.lua, or ./<name>-<target>.lua with --target)",
		},
		{
			name = "--target", value = "target", choices = require("lde.util.targets")(target -> not target.kind),
			text = "Build native dependencies for another platform and embed those (e.g. android-aarch64, windows-x86-64, ios-sim-aarch64)",
		},
		{ name = "--bytecode", text = "Precompile bundled modules to bytecode" },
	},
	run = run,
}

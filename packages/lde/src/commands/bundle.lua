const install = require("lde-core.install")
const build = require("lde-core.build")
const bundle = require("lde-core.bundle")
const console = require("lde-core.base.console")
const format = require("tui.format")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const Package = require("lde-core.package")
const sea = require("sea")

---@param args clap.Args
local function command(args)
	local outFile = args:option("outfile")
	const targetName = args:option("target")

	-- Validate the target first so a typo fails before any build work.
	if targetName then
		const resolved, terr = sea.getTarget(targetName)
		if not resolved then
			errors.raise(terr)
		end ---@cast resolved -nil
		if resolved.kind == "apk" or resolved.kind == "aab" then
			errors.raise("Cannot bundle for " .. targetName .. ": an Android app is made by `lde compile`, use android-aarch64 or android-x86-64")
		elseif resolved.kind == "app" then
			errors.raise("Cannot bundle for " .. targetName
				.. ": an iOS app bundle is made by `lde compile`, use ios-aarch64-app, ios-sim-aarch64-app or ios-sim-x86-64-app")
		elseif resolved.kind == "web" then
			errors.raise("Cannot bundle for the web: a web app is made by `lde compile --target web`")
		end
	end

	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	if not outFile then
		local name = pkg:getName()
		-- A bundle for another machine is named for it, so bundles for several targets can sit side by side.
		if targetName then name = name .. "-" .. targetName end
		outFile = path.join(pkg:getDir(), name .. ".lua")
	end

	-- A host bundle's dependencies are built here; a target's are built by `bundle` itself, which
	-- has to set the target before anything is built for it.
	if not targetName then
		install.dependencies(pkg)
		build.run(pkg)
	end

	const result = bundle(pkg, { bytecode = args:flag("bytecode"), target = targetName })
	if not fs.write(outFile, result --[[@as string]]) then
		const dir = path.dirname(outFile)
		if dir ~= "" and not fs.isdir(dir) then
			errors.raise("Cannot write the bundle to " .. outFile .. ": the folder " .. dir .. " does not exist")
		end
		errors.raise("Cannot write the bundle to " .. outFile)
	end
	console.success("Bundled " .. console.path(outFile), format.bytes(tonumber(fs.stat(outFile)?.size) or 0))
end

return command

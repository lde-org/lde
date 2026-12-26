const ansi = require("ansi")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.error")
const Package = require("lde-core.package")
const sea = require("sea")

---@param args clap.Args
local function compile(args)
	const wantJSON = args:flag("json")
	local timings = nil
	if args:flag("timings") or wantJSON then
		timings = require("lde-core.util.timings")
	end

	local outFile = args:option("outfile")
	const targetName = args:option("target")
	const isShared = args:flag("shared")

	-- Validate the target first so a typo fails before any build work.
	local target
	if targetName then
		const resolved, terr = sea.getTarget(targetName)
		if not resolved then
			errors.raise(terr)
		end ---@cast resolved -nil
		target = resolved
	end

	const pkg, err = Package.open()
	if not pkg then
		errors.raise(err)
	end ---@cast pkg -nil

	if timings then
		timings.begin({
			command = "compile",
			package = pkg:getName(),
			version = require("lde-core.version"),
		})
	end

	-- Only a genuine cross compile gets the target in the default output name.
	local isCross = false
	if target and not sea.isHostTarget(target) then
		isCross = true
	end

	const isAPK = target ~= nil and (target.kind == "apk" or target.kind == "aab")
	const isWeb = target ~= nil and target.kind == "web"
	const isApp = target ~= nil and target.kind == "app"

	if isApp and isShared then
		errors.raise("Cannot build a shared library for " .. assert(target).name
			.. ": iOS forbids loading code at run time")
	end

	if isWeb and isShared then
		errors.raise("Cannot build a shared library for the web")
	end

	if not outFile then
		outFile = path.join(pkg:getDir(), pkg:getName())
		if isAPK then
			outFile = outFile .. "." .. assert(assert(target).kind)
		elseif isApp then
			outFile = outFile .. ".app"
		elseif isCross and targetName then
			outFile = outFile .. "-" .. targetName
		end
	end

	const hostPlatform = jit.os == "Windows" and "windows"
		or jit.os == "OSX" and "macos"
		or jit.os == "BSD" and "freebsd"
		or "linux"
	local platform
	if target then
		platform = target.platform
	else
		platform = hostPlatform
	end
	-- Windows targets get .exe whether native or cross; shared libraries get the platform's library suffix.
	const ext = isShared
		and (platform == "windows" and ".dll" or platform == "macos" and ".dylib" or ".so")
		or (platform == "windows" and ".exe" or "")
	if ext ~= "" and string.sub(outFile, -#ext) ~= ext then
		outFile = outFile .. ext
	end

	-- The directory of a web app is replaced. Its name may well be one that holds something else.
	if isWeb and fs.exists(outFile) and not fs.exists(path.join(outFile, "app.wasm")) then
		local isEmpty = fs.isdir(outFile)
		if isEmpty then
			for _ in fs.readdir(outFile) do isEmpty = false end
		end
		if not isEmpty then
			errors.raise(outFile .. " exists and is not a web app. Delete it, or choose another --outfile")
		end
	end

	local executable = pkg:compile(targetName, { shared = isShared })

	-- Stage beside the destination so the final move is a same-device rename (a cross-device copy would fail with ETXTBSY).
	local staged = outFile .. ".tmp"
	if isApp or isWeb then
		fs.mkdirAll(path.dirname(outFile))
		-- The compiled artifact is a directory. A rename cannot replace an
		-- existing directory, so clear the previous bundle and any interrupted
		-- staging directory first.
		for _, existing in ipairs({ staged, outFile }) do
			if fs.isdir(existing) then
				fs.rmdir(existing)
			elseif fs.exists(existing) then
				fs.delete(existing)
			end
		end
	end
	local ok, moveErr = fs.move(executable, staged)
	if not ok then
		errors.raise("Failed to move executable: " .. (moveErr or "unknown error"))
	end

	const finalOk, finalErr = fs.move(staged, outFile)
	if not finalOk then
		fs.delete(staged)
		errors.raise("Failed to move executable: " .. (finalErr or "unknown error"))
	end

	if timings then
		const reportPath = path.join(pkg:getModulesDir(), wantJSON ? "timings.json" : "timings.html")
		local okWrite, werr
		if wantJSON then
			okWrite, werr = timings.writeJSON(reportPath)
		else
			okWrite, werr = timings.writeHTML(reportPath)
		end
		if not okWrite then
			errors.raise("Failed to write timings report: " .. (werr or "unknown error"))
		end
		ansi.printf("{green}Timings report: {bold}%s", reportPath)
	end

	if isAPK then
		if jit.os ~= "Windows" then ---@cast fs fs.raw.posix
			fs.chmod(outFile, tonumber("644", 8))
		end
		ansi.printf("{green}%s created: %s", assert(target).kind == "aab" and "App Bundle" or "APK", outFile)
		return
	elseif isApp then
		ansi.printf("{green}App bundle created: %s", outFile)
		return
	elseif isWeb then
		ansi.printf("{green}Web app created: %s", outFile)
		return
	elseif jit.os ~= "Windows" then ---@cast fs fs.raw.posix
		fs.chmod(outFile, tonumber("755", 8))
	end

	ansi.printf(isShared and "{green}Shared library created: %s" or "{green}Executable created: %s", outFile)
end

return compile

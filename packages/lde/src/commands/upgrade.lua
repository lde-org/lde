const semver = require("semver")
const ansi = require("ansi")
const path = require("path")
const fs = require("fs")
const env = require("env")
const process = require("process")
const curl = require("curl-sys")
const Archive = require("archive")

const safeJson = require("lde-core.util.json")
const errors = require("lde-core.error")
const ldeVersion = require("lde-core.version")

const releasesUrl = "https://api.github.com/repos/lde-org/lde/releases"

local arch = jit.arch == "arm64" and "aarch64" or "x86-64"
const isAndroid = env.var("ANDROID_ROOT") ~= nil

-- Detect musl by its dynamic loader: musl's ldd has no --version, so a ldd probe can't tell it from glibc.
local libc = ""
if jit.os == "Linux" and not isAndroid then
	const code = process.exec("sh", { "-c", "ls /lib/ld-musl-* >/dev/null 2>&1" })
	if code == 0 then libc = "-musl" end
end

const artifactNames = {
	Windows = "lde-windows-" .. arch .. ".zip",
	Linux = isAndroid ? "lde-android-" .. arch .. ".zip" : "lde-linux-" .. arch .. libc .. ".zip",
	OSX = "lde-macos-" .. arch .. ".zip",
	BSD = "lde-freebsd-" .. arch .. ".zip"
}

const innerNames = {
	Windows = "lde-windows-" .. arch .. ".exe",
	Linux = isAndroid ? "lde-android-" .. arch : "lde-linux-" .. arch .. libc,
	OSX = "lde-macos-" .. arch,
	BSD = "lde-freebsd-" .. arch
}

---@param args clap.Args
local function upgrade(args)
	if env.var("BOOTSTRAP") then
		errors.raise("Cannot run upgrade during bootstrap")
	end

	const shouldForce = args:flag("force")
	const shouldNightly = args:flag("nightly")
	const desiredVersion = args:option("version")

	local releaseUrl
	if shouldNightly then
		releaseUrl = releasesUrl .. "/tags/nightly"
	elseif not desiredVersion then
		releaseUrl = releasesUrl .. "/latest"
	else
		releaseUrl = releasesUrl .. "/tags/v" .. desiredVersion
	end

	const res, err = curl.get(releaseUrl, { url = releaseUrl, headers = { ["User-Agent"] = "lde-upgrade" } })
	if not res then
		errors.raise(("Failed to fetch latest release: %s"):format(err))
	end

	if res.status ~= 200 then
		errors.raise(("Failed to fetch release info: HTTP %d"):format(res.status))
	end

	const releaseInfo, derr = safeJson.decodeJson(res.body)
	if not releaseInfo or not releaseInfo.tag_name or not releaseInfo.assets then
		errors.raise(("Invalid release information received: %s"):format(derr or "missing fields"))
	end

	local latestVersion = string.match(releaseInfo.tag_name, "v?(%d+%.%d+%.%d+)")

	if not shouldNightly then
		if not latestVersion then
			errors.raise("Invalid version format in release tag")
		end

		const runningVersion = ldeVersion
		if not shouldForce and not desiredVersion and semver.compare(latestVersion, runningVersion) <= 0 then
			ansi.printf("{green}You are already running the latest version (%s)", runningVersion)
			return
		end
	end

	local binLocation = env.execPath()
	if not binLocation then
		errors.raise("Could not determine current executable path")
	end

	local artifactName = artifactNames[jit.os]
	if not artifactName then
		errors.raise(("No artifact available for platform: %s"):format(jit.os))
	end

	const innerName = innerNames[jit.os]

	local downloadUrl = nil
	for _, asset in ipairs(releaseInfo.assets) do
		if asset.name == artifactName then
			downloadUrl = asset.browser_download_url
			break
		end
	end

	if not downloadUrl then
		errors.raise(("Could not find download URL for artifact: %s"):format(artifactName))
	end

	local binDir = path.dirname(binLocation)
	const binName = path.basename(binLocation)
	local tempNewLocation = path.join(binDir, binName .. ".new")
	local tempOldLocation = path.join(binDir, binName .. ".old")
	local tempZipLocation = path.join(binDir, binName .. ".zip")
	local tempExtractDir = path.join(binDir, binName .. ".tmp")

	const bar = ansi.progress("Downloading " .. artifactName, { indent = false })

	const dlOk, dlErr = curl.download(downloadUrl, tempZipLocation, {
		url = downloadUrl,
		progress = ansi.downloadProgress(bar)
	})
	if not dlOk then
		bar:fail("Downloading " .. artifactName)
		errors.raise(("Failed to download archive: %s"):format(dlErr))
	end

	bar:done("Downloaded " .. artifactName)

	if not fs.exists(tempZipLocation) then
		errors.raise("Failed to download archive: file not created")
	end

	const extractOk, extractErr = Archive.new(tempZipLocation):extract(tempExtractDir)
	if not extractOk then
		fs.delete(tempZipLocation)
		errors.raise(("Failed to extract archive: %s"):format(extractErr))
	end

	local extractedBinary = path.join(tempExtractDir, innerName)
	if not fs.exists(extractedBinary) then
		fs.delete(tempZipLocation)
		fs.rmdir(tempExtractDir)
		errors.raise(("Binary not found in archive: %s"):format(innerName))
	end

	const stageOk, stageErr = fs.move(extractedBinary, tempNewLocation)
	fs.delete(tempZipLocation)
	if not stageOk then
		fs.rmdir(tempExtractDir)
		errors.raise(("Failed to stage new binary: %s"):format(stageErr))
	end
	fs.rmdir(tempExtractDir)

	-- Remove any leftover .old binary from a previous upgrade (Windows rename fails if dest exists)
	if fs.exists(tempOldLocation) then
		fs.delete(tempOldLocation)
	end

	-- Move current executable to tmp (allows replacement even if running)
	const moveOldSuccess, moveOldErr = fs.move(binLocation, tempOldLocation)
	if not moveOldSuccess then
		fs.delete(tempNewLocation)
		errors.raise(("Failed to move current binary: %s"):format(moveOldErr))
	end

	const moveNewSuccess, moveNewErr = fs.move(tempNewLocation, binLocation)
	if not moveNewSuccess then
		fs.move(tempOldLocation, binLocation)
		fs.delete(tempNewLocation)
		errors.raise(("Failed to install new binary: %s"):format(moveNewErr))
	end

	if jit.os ~= "Windows" then ---@cast fs fs.raw.posix
		fs.chmod(binLocation, tonumber("755", 8))
	end

	fs.delete(tempOldLocation)

	if shouldNightly then
		ansi.printf("{green}Successfully upgraded to nightly build!")
	else
		ansi.printf("{green}Successfully upgraded to version %s!", latestVersion)
	end
end

return upgrade

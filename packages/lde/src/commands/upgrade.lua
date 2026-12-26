const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const semver = require("semver")
const util = require("util")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const ldeVersion = require("lde-core.base.version")
const progress = require("lde-core.base.progress")

const curl = util.lazy(|| -> require("curl-sys"))

const RELEASES = "https://api.github.com/repos/lde-org/lde/releases"
const SYSTEMS = { Windows = "windows", Linux = "linux", OSX = "macos", BSD = "freebsd" } ---@type table<string, string>

---@class lde.upgrade.Release
---@field tag_name string
---@field assets { name: string, browser_download_url: string }[]

--- The program for this machine, as releases call it.
---@return string
local function programName()
	const system = SYSTEMS[jit.os]
	if not system then errors.raise("No artifact available for platform: " .. jit.os) end ---@cast system -nil
	const arch = jit.arch == "arm64" and "aarch64" or "x86-64"
	if jit.os ~= "Linux" then return "lde-" .. system .. "-" .. arch end
	if env.var("ANDROID_ROOT") then return "lde-android-" .. arch end
	-- The dynamic loader tells musl from glibc: the ldd of musl does not know --version.
	const isMusl = process.exec("sh", { "-c", "ls /lib/ld-musl-* >/dev/null 2>&1" }) == 0
	return "lde-linux-" .. arch .. (isMusl and "-musl" or "")
end

---@param url string
---@return lde.upgrade.Release
local function readRelease(url)
	const response, err = curl().get(url, { headers = { ["User-Agent"] = "lde-upgrade" } })
	if not response then errors.raise("Failed to fetch latest release: " .. (err or "unknown error")) end ---@cast response -nil
	if response.status ~= 200 then errors.raise(("Failed to fetch release info: HTTP %d"):format(response.status)) end
	const release, decodeErr = json.decode(response.body)
	if not release or not release.tag_name or not release.assets then
		errors.raise("Invalid release information received: " .. (decodeErr or "missing fields"))
	end
	return release --[[@as lde.upgrade.Release]]
end

--- Downloads the program next to the one that runs.
---@param url string
---@param program string
---@param destination string
local function download(url, program, destination)
	const archive, dir = destination .. ".zip", destination .. ".tmp"
	const activity = progress.start("Downloading " .. program .. ".zip")
	local isDone, err = curl().download(url, archive, { progress = activity:onDownload() })
	activity:finish("Downloaded " .. program .. ".zip")
	if isDone then isDone, err = require("archive").new(archive):extract(dir) end
	if isDone then
		isDone = fs.move(path.join(dir, program .. (jit.os == "Windows" and ".exe" or "")), destination)
		if not isDone then err = program .. " is not in the archive" end
	end
	fs.delete(archive)
	fs.rmdir(dir)
	if not isDone then errors.raise("Failed to download the new version: " .. (err or "unknown error")) end
end

--- Puts the new program in the place of the running one. Windows can rename that, but not overwrite it.
---@param staged string
---@param program string
local function replace(staged, program)
	const old = program .. ".old"
	fs.delete(old)
	if not fs.move(program, old) then
		fs.delete(staged)
		errors.raise("Failed to move current binary: " .. program)
	end
	if not fs.move(staged, program) then
		fs.move(old, program)
		fs.delete(staged)
		errors.raise("Failed to install new binary: " .. program)
	end
	if jit.os ~= "Windows" then
		fs.chmod(program, 0x1ed)
	end
	fs.delete(old)
end

--- The compilers and LuaJIT builds which lde has downloaded.
local function updateToolchains()
	for _, name in ipairs(require("lde-core.native.update")()) do console.success("Updated " .. name) end
end

---@param args clap.Args
local function run(args)
	if env.var("BOOTSTRAP") then errors.raise("Cannot run upgrade during bootstrap") end
	const isForced, isNightly, wanted = args:flag("force"), args:flag("nightly"), args:option("version")
	const name = isNightly and "tags/nightly" or wanted and "tags/v" .. wanted or "latest"
	const release = readRelease(RELEASES .. "/" .. name)

	const latest = release.tag_name:match("v?(%d+%.%d+%.%d+)")
	if not isNightly then
		if not latest then errors.raise("Invalid version format in release tag") end ---@cast latest -nil
		if not isForced and not wanted and semver.compare(latest, ldeVersion) <= 0 then
			console.success("Up to date", "lde " .. ldeVersion)
			return updateToolchains()
		end
	end

	const running = env.execPath()
	if not running then errors.raise("Could not determine current executable path") end ---@cast running -nil
	const program = programName()
	for _, asset in ipairs(release.assets) do
		if asset.name == program .. ".zip" then
			download(asset.browser_download_url, program, running .. ".new")
			replace(running .. ".new", running)
			console.success("Upgraded to " .. (isNightly and "the nightly build" or "lde " .. tostring(latest)))
			return updateToolchains()
		end
	end
	errors.raise("Could not find download URL for artifact: " .. program .. ".zip")
end

---@type lde.Command
return {
	name = "upgrade",
	usage = "lde upgrade",
	summary = "Upgrade lde",
	description = "Upgrade lde to the latest version, and the compilers it has downloaded.",
	options = {
		{ name = "--force", text = "Upgrade even when already on the latest version" },
		{ name = "--nightly", text = "Upgrade to the nightly build" },
		{ name = "--version", value = "version", text = "Upgrade to a specific version" },
	},
	run = run,
}

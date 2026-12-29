--- Downloads the compilers which lde brings, from https://github.com/lde-org/toolchain-dist, and newer ones when they
--- are released.
const fs = require("fs")
const path = require("path")
const process = require("process")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const lock = require("lde-core.base.lock")
const progress = require("lde-core.base.progress")
const downloads = require("lde-core.fetch.download")
const freshness = require("lde-core.fetch.freshness")

const uniqueSuffix = require("util.system").uniqueSuffix

const BASE_URL = "https://github.com/lde-org/toolchain-dist/releases/download/latest/"
const EXTENSION = jit.os == "Windows" and ".7z" or ".tar.xz"

--- In the directory of a compiler: which release it is from.
const RELEASE_FILE = ".lde-release"
const MAX_AGE = 7 * 24 * 60 * 60

--- They are large, and some connections slow.
const TIMEOUT_SECONDS = 60 * 60

---@class lde.toolchain.Download
---@field name string # Of the archive, without its extension.
---@field dir string # Where it goes.
---@field marker string # A file which is there if it is installed.

---@param name string
---@param file string
---@param what string
local function download(name, file, what)
	const activity = progress.start("Downloading " .. what)
	const isDone, err = downloads.file(BASE_URL .. name, file, activity:onDownload(), TIMEOUT_SECONDS)
	activity:finish(isDone and "Downloaded " .. what or nil)
	if not isDone then errors.raise("Failed to download " .. what .. " from " .. BASE_URL .. name .. ": " .. (err or "")) end
end

--- Downloads and unpacks an archive. Windows has no program for these, so it gets one, too.
---@param name string
---@param dir string # For temporary files.
---@return string unpacked # The only directory in the archive.
local function fetch(name, dir)
	const isWindows = jit.os == "Windows"
	const archive, unpacked = path.join(dir, "toolchain" .. EXTENSION), path.join(dir, "extract")
	local extractor, arguments = "tar", { "-xJf", archive, "-C", unpacked }
	if isWindows then
		extractor, arguments = path.join(dir, "7z.exe"), { "x", archive, "-o" .. unpacked, "-y" }
		download("7z-" .. (jit.arch == "arm64" and "aarch64" or "x86_64") .. ".exe", extractor, "7z extractor")
	end
	download(name .. EXTENSION, archive, "the compiler")

	const activity = progress.start("Extracting the compiler")
	fs.mkdir(unpacked)
	const code, _, stderr = process.exec(extractor, arguments)
	activity:finish(code == 0 and "Extracted toolchain" or nil)
	if code ~= 0 then
		errors.raise("Failed to extract toolchain archive"
			.. (isWindows and "" or " (this needs tar and xz)") .. ": " .. (stderr or ""))
	end
	const entries = fs.readdir(unpacked)
	const first = entries and entries()
	return first and first.type == "dir" and path.join(unpacked, first.name) or unpacked
end

--- Moves what is in a directory into another one. `bin` comes last: once the compiler is there, others use it.
---@param from string
---@param to string
---@return boolean
local function moveContents(from, to)
	const names = {} ---@type string[]
	for entry in fs.readdir(from) or || -> nil do names[#names + 1] = entry.name end
	table.sort(names, |a, b| -> a ~= "bin" and (b == "bin" or a < b))
	for _, name in ipairs(names) do
		if not fs.move(path.join(from, name), path.join(to, name)) then return false end
	end
	return true
end

--- The directory itself stays. A build may be locked in already, and Linux knows what it allows by the directory, not by
--- its name.
---@param toolchain lde.toolchain.Download
local function replace(toolchain)
	const temporary = toolchain.dir .. "-tmp-" .. uniqueSuffix()
	const isDone, err = pcall(function()
		const old = path.join(temporary, "old")
		fs.mkdirAll(old)
		const fingerprint = freshness.getFingerprint(BASE_URL .. toolchain.name .. EXTENSION)
		const unpacked = fetch(toolchain.name, temporary)
		freshness.remember(path.join(unpacked, RELEASE_FILE), fingerprint)
		fs.mkdirAll(toolchain.dir)
		-- What was there before stays until the new one is complete. Windows does not move it while it is used.
		if not moveContents(toolchain.dir, old) then
			moveContents(old, toolchain.dir)
			errors.raise("Failed to update the compiler: " .. toolchain.dir .. " is in use")
		end
		if not moveContents(unpacked, toolchain.dir) then
			moveContents(toolchain.dir, unpacked)
			moveContents(old, toolchain.dir)
			errors.raise("Failed to install toolchain: could not move it to " .. toolchain.dir)
		end
	end)
	fs.rmdir(temporary)
	if not isDone then error(err, 0) end
end

--- Installs a compiler if it is missing, or if there is a newer one.
---@param toolchain lde.toolchain.Download
---@param maxAge number? # How long it is used without asking for a newer one. A week by default.
---@return boolean hasChanged
local function installToolchain(toolchain, maxAge)
	const url, release = BASE_URL .. toolchain.name .. EXTENSION, path.join(toolchain.dir, RELEASE_FILE)
	const isCurrent = || -> fs.exists(toolchain.marker) and not freshness.isOutdated(release, url, maxAge or MAX_AGE)
	if isCurrent() then return false end

	-- Several builds may find it missing at the same time. One downloads it, and the others wait.
	const held = lock(toolchain.dir)
	const isInstalled = fs.exists(toolchain.marker)
	local isDone, err, hasChanged = true, nil, false
	if not isCurrent() then
		isDone, err = pcall(replace, toolchain)
		hasChanged = isDone
	end
	held:unlock()
	if isDone then return hasChanged end
	if not isInstalled then error(err, 0) end
	-- An old compiler is better than none.
	console.warning(errors.message(err))
	freshness.remember(release, nil)
	return false
end

return installToolchain

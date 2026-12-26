--- Downloads the compilers which lde brings, from https://github.com/lde-org/toolchain-dist.
const fs = require("fs")
const installLock = require("dirlock")
const path = require("path")
const process = require("process")
const util = require("util")

const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")

const uniqueSuffix = require("util.system").uniqueSuffix
const curl = util.lazy(|| -> require("curl-sys"))

const BASE_URL = "https://github.com/lde-org/toolchain-dist/releases/download/latest/"

---@class lde.toolchain.Download
---@field name string # Of the archive, without its extension.
---@field dir string # Where it goes.
---@field marker string # A file which is there if it is installed.

---@param url string
---@param file string
---@param what string
---@param lock dirlock.Lock?
local function download(url, file, what, lock)
	const activity = progress.start("Downloading " .. what)
	const keepLock, show = installLock.toucher(lock), activity:onDownload()
	const isDone, err = curl().download(url, file, {
		---@param total number
		---@param received number
		progress = function(total, received)
			keepLock()
			return show(total, received)
		end,
	})
	activity:finish(isDone and "Downloaded " .. what or nil)
	if not isDone then errors.raise("Failed to download " .. what .. " from " .. url .. ": " .. (err or "")) end
end

--- Downloads and unpacks an archive. Windows has no program for these, so it gets one, too.
---@param name string
---@param dir string # For temporary files.
---@param lock dirlock.Lock?
---@return string unpacked # The only directory in the archive.
local function fetch(name, dir, lock)
	const isWindows = jit.os == "Windows"
	const extension = isWindows and ".7z" or ".tar.xz"
	const archive, unpacked = path.join(dir, "toolchain" .. extension), path.join(dir, "extract")
	local extractor, arguments = "tar", { "-xJf", archive, "-C", unpacked }
	if isWindows then
		extractor, arguments = path.join(dir, "7z.exe"), { "x", archive, "-o" .. unpacked, "-y" }
		const processor = jit.arch == "arm64" and "aarch64" or "x86_64"
		download(BASE_URL .. "7z-" .. processor .. ".exe", extractor, "7z extractor", lock)
	end
	download(BASE_URL .. name .. extension, archive, "the compiler", lock)

	const activity = progress.start("Extracting the compiler")
	installLock.touch(lock)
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

--- Installs a compiler if it is missing.
---@param toolchain lde.toolchain.Download
local function installToolchain(toolchain)
	if fs.exists(toolchain.marker) then return end
	-- Several builds may find it missing at the same time. One downloads it, and the others wait.
	const lock = installLock.acquire(toolchain.dir)
	const temporary = toolchain.dir .. "-tmp-" .. uniqueSuffix()
	const isDone, err = pcall(function()
		if fs.exists(toolchain.marker) then return end
		fs.mkdirAll(temporary)
		const unpacked = fetch(toolchain.name, temporary, lock)
		-- What an installation that was interrupted left there.
		if fs.exists(toolchain.dir) then fs.rmdir(toolchain.dir) end
		if not fs.move(unpacked, toolchain.dir) and not fs.exists(toolchain.marker) then
			errors.raise("Failed to install toolchain: could not move it to " .. toolchain.dir)
		end
	end)
	if fs.exists(temporary) then fs.rmdir(temporary) end
	installLock.release(lock)
	if not isDone then error(err, 0) end
end

return installToolchain

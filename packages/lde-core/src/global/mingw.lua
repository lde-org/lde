--- Downloads the compilers lde brings: the Windows toolchain and the one for the web.

const fs = require("fs")
const path = require("path")
const process = require("process")
const ansi = require("ansi")
const env = require("env")
const util = require("util")

const lde = require("lde-core")
const dirs = require("lde-core.global.dirs")
const installLock = require("lde-core.package.install.lock")
const curl = util.lazy(|| -> require("curl-sys"))

local M = {}

const TOOLCHAIN_BASE = "https://github.com/lde-org/toolchain-dist/releases/download/latest"

--- Whether an explicit SEA_CC override resolves. getCCBin uses it directly, so
--- the bundled toolchain is only needed when lde has to supply the compiler.
--- Probed once: the pipeline never changes SEA_CC mid-run, and native builds
--- call ensureMingw once per module.
local seaCcUsable = nil
local function hasSeaCc()
	if seaCcUsable == nil then
		const override = env.var("SEA_CC")
		seaCcUsable = override ~= nil and override ~= ""
			and process.exec(override, { "--version" }) == 0
	end
	return seaCcUsable
end

--- Wraps a download progress callback so a long download keeps the install
--- lock fresh. curl aborts only when the callback returns a truthy value.
---@param handle lde.install.Lock?
---@param progress curl.CurlProgressCallback?
local function heartbeat(handle, progress)
	local lastTouch = 0
	---@type curl.CurlProgressCallback
	local function onProgress(dltotal, dlnow, ultotal, ulnow)
		local now = os.time()
		if now ~= lastTouch then
			installLock.touch(handle)
			lastTouch = now
		end
		if progress then return progress(dltotal, dlnow, ultotal, ulnow) end
		return nil
	end
	return onProgress
end

---@class lde.toolchain.Download
---@field name string # asset name without extension
---@field dir string # where it goes
---@field marker string # file whose presence means that it is installed

--- Downloads a toolchain from toolchain-dist: a .7z on Windows, which needs an
--- extractor of its own, and a .tar.xz for the system's tar everywhere else.
--- Each has a single top-level directory.
---@param toolchain lde.toolchain.Download
function M.install(toolchain)
	if fs.exists(toolchain.marker) then return end

	-- Parallel native builds (test shards, concurrent installs) can reach
	-- first-run setup together. One process installs while the others wait;
	-- without the lock they all download and one may remove the shared temp
	-- directory while another is still writing into it.
	const handle = installLock.acquire(toolchain.dir)
	-- The lock holder may have installed the toolchain while we waited.
	if fs.exists(toolchain.marker) then
		installLock.release(handle)
		return
	end

	-- A unique temp dir keeps a retry after a stale-lock steal from writing
	-- over the files another process is reading.
	const token = (path.basename(os.tmpname()):gsub("[^%w]", ""))
	const tmpDir = toolchain.dir .. "-tmp-" .. (token ~= "" and token or tostring(os.time()))
	local ok, err = pcall(function()
		fs.mkdir(tmpDir)

		---@param url string
		---@param dest string
		---@param what string
		local function download(url, dest, what)
			const bar = lde.isVerbose ? ansi.progress("Downloading " .. what) : nil
			const downloaded, dlErr = curl().download(url, dest,
				{ progress = heartbeat(handle, bar and ansi.downloadProgress(bar) or nil) })
			if not downloaded then
				if bar then bar:fail("Downloading " .. what) end
				lde.error.raise("Failed to download " .. what .. " from " .. url .. ": " .. (dlErr or ""))
			end
			if bar then bar:done("Downloaded " .. what) end
		end

		const isWindows = jit.os == "Windows"
		const archivePath = path.join(tmpDir, isWindows and "toolchain.7z" or "toolchain.tar.xz")
		const extractDir = path.join(tmpDir, "extract")
		local extractor, extractArgs = "tar", { "-xJf", archivePath, "-C", extractDir }
		if isWindows then
			extractor = path.join(tmpDir, "7z.exe")
			extractArgs = { "x", archivePath, "-o" .. extractDir, "-y" }
			download(TOOLCHAIN_BASE .. "/7z-" .. (jit.arch == "arm64" and "aarch64" or "x86_64") .. ".exe", extractor,
				"7z extractor")
		end
		download(TOOLCHAIN_BASE .. "/" .. toolchain.name .. (isWindows and ".7z" or ".tar.xz"), archivePath, "toolchain")

		const bar = lde.isVerbose ? ansi.progress("Extracting toolchain") : nil
		installLock.touch(handle)
		fs.mkdir(extractDir)
		const code, _, stderr = process.exec(extractor, extractArgs)
		if code ~= 0 then
			if bar then bar:fail() end
			lde.error.raise("Failed to extract toolchain archive"
				.. (isWindows and "" or " (this needs tar and xz)") .. ": " .. (stderr or ""))
		end

		const iter = fs.readdir(extractDir)
		const first = iter and iter()
		const sourceDir = first and first.type == "dir" and path.join(extractDir, first.name) or extractDir

		-- A crash mid-install can leave a partial tree; replace it under the lock.
		if fs.exists(toolchain.dir) then fs.rmdir(toolchain.dir) end
		const moved, moveErr = fs.move(sourceDir, toolchain.dir)
		if not moved and not fs.exists(toolchain.marker) then
			lde.error.raise("Failed to install toolchain: " .. (moveErr or "move failed"))
		end

		if bar then bar:done("Extracted toolchain") end
	end)

	fs.rmdir(tmpDir)
	installLock.release(handle)
	if not ok then error(err, 0) end
end

--- Ensures a toolchain exists at ~/.lde/mingw (Windows only).
--- Supports x86-64 and aarch64 (ARM64) Windows.
---@param opts? { arch?: string } # override jit.arch for cross-compilation
function M.ensureMingw(opts)
	if jit.os ~= "Windows" then return end

	const arch = opts?.arch ?? jit.arch
	const urlArch = arch == "x64" and "x86-64" or arch == "arm64" and "aarch64" or nil
	if not urlArch then
		lde.error.raise("Unsupported architecture for toolchain: " .. arch)
	end

	const mingwDir = dirs.getMingwDir()
	const gccPath = path.join(mingwDir, "bin", "gcc.exe")
	if fs.exists(gccPath) then return end

	-- A `gcc` on PATH is not a substitute: getCCBin prefers clang for Windows
	-- builds, and images such as the GitHub Windows runner ship an MSVC-targeted
	-- clang that cannot link the LuaJIT dist's GNU archive. Only the bundled
	-- llvm-mingw is known to match that dist, so install it whenever lde has no
	-- compiler of its own. An explicit SEA_CC is such a compiler: use it and
	-- skip the download, which also keeps CI from fetching a toolchain during
	-- the test run.
	if hasSeaCc() then return end

	M.install({ name = "toolchain-windows-" .. urlArch, dir = mingwDir, marker = gccPath })
end

return M

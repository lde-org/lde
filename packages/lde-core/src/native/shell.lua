--- The shell that runs scripts. On Windows lde brings one with its compiler, and cmd.exe is used without it.
const env = require("env")
const fs = require("fs")
const path = require("path")

const dirs = require("lde-core.home.dirs")

const shell = {}

---@return string? # The sh.exe that lde brings, on Windows.
local function getBundled()
	const file = path.join(dirs.getMingwDir(), "bin", "sh.exe")
	return jit.os == "Windows" and fs.exists(file) and file or nil
end

---@return string shell
---@return string flag
---@return boolean isCmd # cmd.exe, which has rules of its own for quotes.
function shell.getScriptShell()
	if jit.os ~= "Windows" then return "sh", "-c", false end
	const bundled = getBundled()
	if bundled then return bundled, "-c", false end
	return "cmd", "/c", true
end

--- What to start for one command line.
---@param commandLine string
---@return string shell
---@return string[] arguments
---@return boolean isCmd
function shell.getShellExec(commandLine)
	const program, flag, isCmd = shell.getScriptShell()
	-- With /s, cmd.exe removes the first and the last quote and nothing else. Otherwise it may be one of the command.
	if isCmd then return program, { "/s", flag, '"' .. commandLine .. '"' }, true end
	return program, { flag, commandLine }, false
end

--- The shell for a `#!` line, which needs an absolute path. It is not always /bin/sh: Termux has it elsewhere.
---@return string
function shell.getShellPath()
	if jit.os == "Windows" then return getBundled() or env.var("COMSPEC") or "cmd.exe" end
	local found ---@type string?
	for dir in (env.var("PATH") or ""):gmatch("[^:]+") do
		const candidate = path.join(dir, "sh")
		const stat = fs.stat(candidate)
		-- Some file systems of Android know no permissions, so one that seems not to be executable may do.
		if stat and (stat.mode or 0) & 0x49 ~= 0 then return candidate end
		if stat then found = found or candidate end
	end
	return found or "/bin/sh"
end

return shell

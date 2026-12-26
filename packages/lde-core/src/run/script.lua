--- Runs what is in "scripts" of lde.json, with the shell of the system.
const process = require("process")

const errors = require("lde-core.base.error")
const shell = require("lde-core.native.shell")

const script = {}

--- Makes one argument of a text, whatever is in it.
---@param text string
---@param isCmd boolean? # For cmd.exe.
---@return string
function script.quote(text, isCmd)
	if isCmd then return '"' .. text:gsub('"', '""') .. '"' end
	return "'" .. text:gsub("'", "'\\''") .. "'"
end

---@param text string?
---@return string?
local function unlessEmpty(text) return text ~= "" and text or nil end

---@param package lde.Package
---@param name string # In lde.json.
---@param isCaptured boolean? # Return what it prints, instead of showing it.
---@param args string[]? # Added to the command.
---@return boolean isDone
---@return string? output # Or why it failed.
function script.run(package, name, isCaptured, args)
	local command = package:readConfig().scripts?.[name]
	if not command then errors.raise("No script named '" .. name .. "' in lde.json") end

	const isCmd = select(3, shell.getScriptShell())
	for _, arg in ipairs(args or {}) do command ..= " " .. script.quote(arg, isCmd) end

	const stream = isCaptured and "pipe" or "inherit"
	const program, arguments = shell.getShellExec(command)
	const exitCode, stdout, stderr = process.exec(program, arguments, {
		cwd = package:getDir(), stdout = stream, stderr = stream,
		-- cmd.exe has rules of its own for quotes, and `getShellExec` followed them already.
		unsafe = isCmd,
	})
	if exitCode == 0 then return true, stdout or stderr end
	return false, unlessEmpty(stdout) or unlessEmpty(stderr)
		or "Script exited with " .. (exitCode and "exit code " .. exitCode or "an unknown error")
end

return script

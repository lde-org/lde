--- Runs what is in "scripts" of lde.json, with the shell of the system.
const process = require("process")

const errors = require("lde-core.base.error")
const toolchain = require("lde-core.native.toolchain")

const script = {}

--- Quote a single argument for the shell that will run the script so it is
--- received verbatim: POSIX sh single quotes, cmd.exe double quotes.
---@param arg string
---@param isCmd boolean? # cmd.exe escaping instead of POSIX
local function shellQuote(arg, isCmd)
	if isCmd then
		return '"' .. arg:gsub('"', '""') .. '"'
	end
	return "'" .. arg:gsub("'", "'\\''") .. "'"
end

--- Quotes one argument for the shell `getScriptShell` returned (cmd.exe doubles
--- quotes; POSIX single-quotes).
---@param arg string
---@param isCmd boolean?
---@return string
script.quote = shellQuote

---@param package lde.Package
---@param name string # Name of a script defined in lde.json scripts table
---@param isCapture boolean? # If true, isCapture stdout/stderr instead of inheriting them
---@param args string[]? # Extra args appended to the script command (e.g. from `-- <args>`)
---@return boolean?
---@return string?
function script.run(package, name, isCapture, args)
	const scripts = package:readConfig().scripts
	if not scripts or not scripts[name] then
		errors.raise("No script named '" .. name .. "' in lde.json")
	end ---@cast scripts -nil
	const opts = { cwd = package:getDir() }
	if not isCapture then
		opts.stdout = "inherit"
		opts.stderr = "inherit"
	end

	local cmd = scripts[name]
	local _, _, isCmd = toolchain.getScriptShell()
	if args and #args > 0 then
		local quoted = {}
		for i = 1, #args do
			quoted[i] = shellQuote(args[i], isCmd)
		end
		cmd = cmd .. " " .. table.concat(quoted, " ")
	end

	-- cmd.exe re-parses the line with its own quote rules, so pass it through
	-- verbatim instead of the MSVCRT-style per-arg escaping process applies on
	-- Windows; getShellExec also compensates for /c's quote stripping.
	const shellBin, shellArgs, isCmdShell = toolchain.getShellExec(cmd)
	if isCmdShell then opts.unsafe = true end

	const code, stdout, stderr = process.exec(shellBin, shellArgs, opts)
	if code == 0 then return true, stdout or stderr end
	-- process.exec returns empty strings (not nil) when the child wrote nothing;
	-- treat those as absent so a silent failure reports its exit code.
	if stdout and stdout ~= "" then return nil, stdout end
	if stderr and stderr ~= "" then return nil, stderr end
	return nil, "Script exited with " .. (code and ("exit code " .. tostring(code)) or "an unknown error")
end

return script

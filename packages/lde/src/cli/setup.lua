--- `lde --setup`: puts lde's directories on PATH, and `ldx` next to lde.
const fs = require("fs")
const path = require("path")
const process = require("process")

const console = require("lde-core.base.console")
const dirs = require("lde-core.home.dirs")
const shell = require("lde-core.native.shell")

---@param command string
---@return string? output # Nothing if it failed.
local function powershell(command)
	const code, output = process.exec("powershell", { "-NoProfile", "-Command", command })
	return code == 0 and output or nil
end

local function updatePathOnWindows()
	const read = powershell('[Environment]::GetEnvironmentVariable("Path","User")')
	if not read then return console.error("Failed to read PATH from the registry") end
	const current = read:gsub("%s+$", "")

	const missing = {} ---@type string[]
	for _, dir in ipairs({ dirs.getDir(), dirs.getToolsDir() }) do
		if not current:find(dir, 1, true) then missing[#missing + 1] = dir end
	end
	if #missing == 0 then return console.success("PATH is up to date") end

	const separator = current ~= "" and current:sub(-1) ~= ";" and ";" or ""
	const changed = current .. separator .. table.concat(missing, ";")
	if not powershell(('[Environment]::SetEnvironmentVariable("Path","%s","User")'):format(changed)) then
		return console.error("Failed to update PATH")
	end
	for _, dir in ipairs(missing) do console.added(dir, "PATH") end
	console.hint("Restart your terminal, so that it finds lde.")
end

--- The file of a shell which mentions lde already, otherwise the first one there is.
---@param home string
---@param marker string
---@return string file
---@return string content
local function findProfile(home, marker)
	local first ---@type string?
	for _, name in ipairs({ ".zshrc", ".zprofile", ".bashrc", ".bash_profile", ".profile" }) do
		const file = path.join(home, name)
		const content = fs.read(file)
		if content and content:find(marker, 1, true) then return file, content end
		if content and not first then first = file end
	end
	const file = first or path.join(home, jit.os == "OSX" and ".zshrc" or ".profile")
	return file, fs.read(file) or ""
end

local function updatePathOnUnix()
	-- With LDE_HOME the tools are there, and it may change.
	const hasLdeHome = (os.getenv("LDE_HOME") or "") ~= ""
	const marker = hasLdeHome and "LDE_HOME" or ".lde"
	const dir = hasLdeHome and "$LDE_HOME" or "$HOME/.lde"
	const line = 'export PATH="' .. dir .. ":" .. dir .. '/tools:$PATH"'

	const file, content = findProfile(os.getenv("HOME") or "", marker)
	if content:find(marker .. "/tools", 1, true) then
		return console.success("PATH is up to date", console.path(file))
	end
	const changed, count = content:gsub('export PATH="[^"\n]*' .. marker:gsub("%p", "%%%0") .. '[^"\n]*"', (line:gsub("%%", "%%%%")))
	const updated = count > 0 and changed or content .. "\n# Added by lde\n" .. line .. "\n"
	if not fs.write(file, updated) then return console.error("Failed to write " .. console.path(file)) end
	console.success("Updated PATH", console.path(file))
	console.hint("Restart your shell or run: source " .. console.path(file))
end

--- `ldx` is short for `lde x`.
local function installLdx()
	const isWindows = jit.os == "Windows"
	const file = path.join(dirs.getDir(), isWindows and "ldx.cmd" or "ldx")
	fs.mkdirAll(dirs.getDir())
	fs.write(file, isWindows and "@echo off\r\nlde x %*\r\n" or "#!" .. shell.getShellPath() .. '\nexec lde x "$@"\n')
	if jit.os ~= "Windows" then
		if not fs.chmod(file, 0x1ed) then console.warning("Failed to make ldx executable") end
	end
	console.added("ldx", console.path(file))
end

local function setup()
	if jit.os == "Windows" then updatePathOnWindows() else updatePathOnUnix() end
	installLdx()
end

return setup

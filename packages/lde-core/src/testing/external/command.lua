--- Runs `test.script` with Lua, or `test.command` with the shell.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")

const script = require("lde-core.run.script")
const shell = require("lde-core.native.shell")

---@param run lde.testing.ExternalRun
---@param name string
---@return lde.testing.External?
---@return string? err
local function runScript(run, name)
	const file = run.interpreter:expand(name)
	if not fs.exists(path.join(run.package:getDir(), file)) then
		return nil, "Test script " .. file .. " does not exist"
	end
	return { exitCode = run.interpreter:run(run, { file, unpack(run.flags) }) }
end

---@param run lde.testing.ExternalRun
---@param command string
---@return lde.testing.External
local function runCommand(run, command)
	const isCmd = select(3, shell.getScriptShell())
	local line = run.interpreter:expand(command)
	for _, flag in ipairs(run.flags) do line ..= " " .. script.quote(flag, isCmd) end

	-- The command may well start a plain `lua`.
	const separator = jit.os == "Windows" ? ";" : ":"
	const program, arguments = shell.getShellExec(line)
	const exitCode = process.exec(program, arguments, {
		cwd = run.package:getDir(),
		env = {
			LUA_PATH = run.modules.LUA_PATH,
			LUA_CPATH = run.modules.LUA_CPATH,
			PATH = run.interpreter.directory .. separator .. (env.var("PATH") or ""),
		},
		stdout = "inherit",
		stderr = "inherit",
		unsafe = isCmd,
	}) or 1
	return { exitCode = exitCode, command = exitCode ~= 0 and line or nil }
end

---@type lde.testing.Backend
const command = {
	dependencies = {},
	run = function(run)
		const declared = run.spec.test
		if declared and declared.command and not declared.script then return runCommand(run, declared.command) end
		return runScript(run, declared?.script or "test.lua")
	end,
}

return command

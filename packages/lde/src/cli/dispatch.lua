--- Finds what the first word after `lde` is: a command, a file or a script of lde.json.
const clap = require("clap")
const fs = require("fs")

const dirs = require("lde-core.home.dirs")
const errors = require("lde-core.base.error")
const list = require("lde.cli.list")
const worker = require("lde.cli.worker")

--- These only print something, so they leave no directories behind.
const PRINTING = { help = true, completion = true } ---@type table<string, true>

---@param name string
---@return boolean
local function looksLikePath(name)
	if jit.os == "Windows" then name = name:gsub("^%a:", ""):gsub("\\", "/") end
	return name:find("^%.?%.?/") ~= nil or name:sub(1, 2) == "~/"
end

--- Runs a script of the package here. Returns false if it has none with this name.
---@param name string
---@param args clap.Args
---@return boolean
local function runScript(name, args)
	const pkg = require("lde-core.package").open()
	const scripts = pkg and pkg:readConfig().scripts
	if not pkg or not scripts or not scripts[name] then return false end

	const hasArgs, dashAt = args:flag("")
	const scriptArgs = hasArgs and args:drain((dashAt or 0) + 1) or {}
	require("lde.util.project").prepare(pkg)
	const isDone, err = require("lde-core.run.script").run(pkg, name, nil, scriptArgs)
	if not isDone then
		errors.raise("Script '" .. name .. "' failed: " .. (err or "exited with a non-zero exit code"))
	end
	return true
end

---@param name string
---@param args clap.Args
local function dispatch(name, args)
	const hidden = worker[name]
	if hidden then return hidden(args) end

	if not PRINTING[name] then dirs.createAll() end
	const command = list.find(name)
	if command then
		command.run(args)
	elseif fs.exists(name) then
		list.get("run").run(clap.parse({ name, unpack(args:drain()) }))
	elseif not runScript(name, args) then
		if looksLikePath(name) then errors.raise("No file at path '" .. name .. "'") end
		list.get(name) -- Raises the error.
	end
end

return dispatch

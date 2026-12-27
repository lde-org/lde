--- Two modules may each bring a function of the same name, and a program can only have one. So all object files of one of
--- them become a single one, which shows nothing but the function that Lua calls.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")

const target = require("lde-core.base.target")
const toolchain = require("lde-core.native.toolchain")

const OBJCOPY = { "objcopy", "llvm-objcopy" }

---@param program string
---@param args string[]
---@return boolean
local function run(program, args)
	const isStarted, code = pcall(process.exec, program, args)
	return isStarted and code == 0
end

---@return boolean
local function isApple()
	const wanted = target.get()
	if not wanted then return jit.os == "OSX" end
	return wanted.platform == "macos" or wanted.ios ~= nil and wanted.ios ~= false
end

---@param file string # The library.
---@param objects string[]
---@param opener string # `luaopen_*`
---@return string? object # nil if there is nothing here to do that with, as on Windows.
return function(file, objects, opener)
	if jit.os == "Windows" or target.get()?.platform == "windows" or target.get()?.kind == "web" then return nil end
	const output = path.join(path.dirname(file), ".lde-static", "alone", path.basename(file) .. ".o")
	fs.mkdirAll(path.dirname(output))
	const args = { "-r", "-nostdlib", "-o", output } ---@type string[]
	args[#args + 1] = toolchain.getTargetFlag()
	for _, object in ipairs(objects) do args[#args + 1] = object end
	if isApple() then
		args[#args + 1] = "-Wl,-exported_symbol,_" .. opener
		return run(toolchain.getCCBin(), args) and output or nil
	end
	if not run(toolchain.getCCBin(), args) then return nil end
	for _, program in ipairs(OBJCOPY) do
		for dir in (env.var("PATH") or ""):gmatch("[^:]+") do
			const place = path.join(dir, program)
			if fs.isfile(place) and run(place, { "--keep-global-symbol=" .. opener, output }) then return output end
		end
	end
	return nil
end

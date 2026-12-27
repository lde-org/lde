const confinement = require("lde-core.build.confinement")
const fs = require("fs")
const launch = require("lde-build.launch")
const path = require("path")

--- Windows would look for a program where lde itself finds some, and not where the build does.
---@param program string
---@param searchPath string?
---@return string
local function resolve(program, searchPath)
	if jit.os ~= "Windows" or program:find("[/\\]") then return program end
	for dir in (searchPath or ""):gmatch("[^;]+") do
		for _, name in ipairs({ program .. ".exe", program }) do
			const file = path.join(dir, name)
			if name:find("%.%a+$") and fs.isfile(file) then return file end
		end
	end
	return program
end

--- Runs a program in the directory of the rock. The user has to allow that.
---@param rockContext lde.build.RockContext
---@param program string
---@param args string[]
---@param variables table<string, string>
---@param more { what: string?, writable: string[]?, dir: string? }? # `what` is told to the user, if the name of the program does not say it.
---@return string? err # Nothing if it went well.
return function(rockContext, program, args, variables, more)
	const how, policy = rockContext.launcher:prepare({
		what = more?.what or "run " .. path.basename(program), variables = variables, writable = more?.writable,
	})
	const code, _stdout, stderr = launch.exec(how, resolve(program, variables.PATH), args, { cwd = more?.dir or rockContext.dir, stdout = "pipe", stderr = "pipe" })
	if code ~= 0 then return stderr and stderr ~= "" and stderr or "exited with code " .. tostring(code) end
	if not policy then return nil end
	-- lde copies what it has made, and would follow a link to a file which the program could not read.
	for _, dir in ipairs({ rockContext.outputDir, rockContext.stageDir, unpack(more?.writable or {}) }) do
		const escape = confinement.findEscape(dir, policy)
		if escape then return "it left a link which leads out of its directory: " .. escape end
	end
	return nil
end

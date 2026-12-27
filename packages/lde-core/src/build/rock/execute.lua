const confinement = require("lde-core.build.confinement")
const launch = require("lde-build.launch")

--- Runs a program in the directory of the rock. The user has to allow that.
---@param rockContext lde.build.RockContext
---@param program string
---@param args string[]
---@param variables table<string, string>
---@param more { usesNetwork: boolean?, writable: string[]? }?
---@return string? err # Nothing if it went well.
return function(rockContext, program, args, variables, more)
	const how, policy = rockContext.launcher:prepare({
		actions = more?.usesNetwork and { "sh", "net" } or { "sh" }, variables = variables, writable = more?.writable,
	})
	const code, _stdout, stderr = launch.exec(how, program, args, { cwd = rockContext.dir, stdout = "pipe", stderr = "pipe" })
	if code ~= 0 then return stderr and stderr ~= "" and stderr or "exited with code " .. tostring(code) end
	if not policy then return nil end
	-- lde copies what it has made, and would follow a link to a file which the program could not read.
	for _, dir in ipairs({ rockContext.outputDir, rockContext.stageDir, unpack(more?.writable or {}) }) do
		const escape = confinement.findEscape(dir, policy)
		if escape then return "it left a link which leads out of its directory: " .. escape end
	end
	return nil
end

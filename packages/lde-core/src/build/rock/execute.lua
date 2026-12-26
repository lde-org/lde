const process = require("process")

--- Runs a program in the directory of the rock.
---@param dir string
---@param program string
---@param args string[]
---@param variables table<string, string>?
---@return string? err # Nothing if it went well.
return function(dir, program, args, variables)
	const code, _, stderr = process.exec(program, args, { cwd = dir, env = variables })
	if code == 0 then return nil end
	return stderr and stderr ~= "" and stderr or "exited with code " .. tostring(code)
end

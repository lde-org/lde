--- Runs lde as a user would.
const ansi = require("ansi")
const env = require("env")
const process = require("process")

---@class tests.Result
---@field isDone boolean
---@field output string # What the user sees, without colors.
---@field stdout string
---@field stderr string

---@param args string[]
---@param cwd string?
---@param options process.Options?
---@return tests.Result
return function(args, cwd, options)
	const code, stdout, stderr = process.exec(assert(env.execPath()), args, { cwd = cwd, stdin = options?.stdin, env = options?.env })
	const out = ansi.strip(stdout or ""):gsub("\r\n", "\n")
	const err = ansi.strip(stderr or ""):gsub("\r\n", "\n")
	return { isDone = code == 0, output = out .. err, stdout = out, stderr = err }
end

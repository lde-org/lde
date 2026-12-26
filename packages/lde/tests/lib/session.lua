--- Starts lde in the background, for commands that run until they are killed.
const env = require("env")
const fs = require("fs")
const process = require("process")
const sleep = require("util.system").sleep

const TIMEOUT_MILLISECONDS, STEP_MILLISECONDS = 20000, 10

---@param args string[]
---@param dir string
---@param use fun(waitFor: fun(file: string, text: string)) # `waitFor` returns when the file has the text.
---@return string output
return function(args, dir, use)
	const child = assert(process.spawn(assert(env.execPath()), args, { cwd = dir, stdout = "pipe", stderr = "pipe" }))
	---@param file string
	---@param text string
	local function waitFor(file, text)
		for _ = 1, TIMEOUT_MILLISECONDS / STEP_MILLISECONDS do
			if (fs.read(file) or ""):gsub("\r\n", "\n"):find(text, 1, true) then return end
			sleep(STEP_MILLISECONDS)
		end
		error("'" .. text .. "' did not appear in: " .. (fs.read(file) or "nothing"), 0)
	end
	const isDone, err = pcall(use, waitFor)
	child:kill(true)
	const _, stdout, stderr = child:wait()
	const output = require("ansi").strip((stdout or "") .. (stderr or ""))
	if not isDone then error(tostring(err) .. "\nlde printed: " .. output, 0) end
	return output
end

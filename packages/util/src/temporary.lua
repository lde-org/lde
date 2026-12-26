--- Directories for temporary files, which belong to one process only.
const env = require("env")
const fs = require("fs")
const path = require("path")
const system = require("util.system")

const temporary = {}

--- Makes a new empty directory. Another process may do the same at this moment.
---@return string
function temporary.make()
	const parent = env.tmpdir()
	-- Short, as the path of a socket may only have about a hundred characters.
	const name = ("lde-%x%s-"):format(os.time() % 0x10000, system.uniqueSuffix():sub(-6))
	for attempt = 1, 1000 do
		const directory = path.normalize(path.join(parent, name .. attempt))
		if fs.mkdir(directory) then return directory end
	end
	error("could not make a directory in " .. parent, 0)
end

---@param directory string
function temporary.remove(directory)
	-- What was started there and still runs may change it meanwhile.
	pcall(fs.rmdir, directory)
end

--- The environment variables which make `env.tmpdir()` return this directory.
---@param directory string
---@return table<string, string>
function temporary.variables(directory)
	if jit.os == "Windows" then return { TEMP = directory, TMP = directory } end
	return { TMPDIR = directory }
end

return temporary

--- Packages of strangers run code while they are built and loaded. With bubblewrap, they can only write to one directory,
--- and the home of the user is empty.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")

---@class harness.Jail
---@field dir string # All that can be written to. The home is `home` in there.
---@field programs table<string, string>? # Files which are put into PATH, by the name they get.
---@field reads table<string, string>? # Directories which are only read, by the place they get below `dir`.
---@field sysroot string? # What lies over the system: `usr` with headers of libraries, say.
---@field variables table<string, string>?
---@field isOffline boolean?

const jail = {}

---@return boolean
function jail.isPossible() return jit.os == "Linux" and process.exec("bwrap", { "--version" }) == 0 end

--- What to start instead of a program.
---@param options harness.Jail
---@param program string
---@param args string[]
---@return string program
---@return string[] args
function jail.wrap(options, program, args)
	const all = { "--ro-bind", "/", "/" }
	---@param ... string
	local function add(...)
		for _, arg in ipairs({ ... }) do all[#all + 1] = arg end
	end
	if options.sysroot then add("--overlay-src", "/usr", "--overlay-src", path.join(options.sysroot, "usr"), "--ro-overlay", "/usr") end
	add("--dev", "/dev", "--proc", "/proc", "--tmpfs", "/tmp", "--tmpfs", "/home", "--tmpfs", fs.realpath(env.var("HOME") or "/root") or "/root")
	for name, file in pairs(options.programs or {}) do add("--ro-bind", assert(fs.realpath(file), file .. " is missing"), "/tmp/bin/" .. name) end
	add("--bind", options.dir, options.dir)
	for place, source in pairs(options.reads or {}) do add("--ro-bind", assert(fs.realpath(source), source .. " is missing"), path.join(options.dir, place)) end
	add( "--setenv", "HOME", path.join(options.dir, "home"))
	add("--setenv", "PATH", "/tmp/bin:/usr/bin:/usr/sbin:/bin")
	for name, value in pairs(options.variables or {}) do add("--setenv", name, value) end
	if options.isOffline then add("--unshare-net") end
	add("--unshare-pid", "--new-session", "--die-with-parent", program, unpack(args))
	return "bwrap", all
end

return jail

--- What to link for a library that lde built: a small file beside it. lde-build writes the same format, but cannot
--- use this file, as it is below lde-core.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const system = require("util.system")

const VERSION = "v1"
const READ_ATTEMPTS, READ_WAIT_MILLISECONDS = 100, 20

---@class lde.staticlib.Info
---@field objects string[] # Object files, best with absolute paths.
---@field libs string[] # What else the linker needs: -l and -L options, and archives.
---@field libdirs string[]?

const metadata = {
	--- Starts with a dot, so that it is never taken for a module.
	DIR = ".lde-static",
}

---@param dir string
---@param library string # Its name in `dir`.
---@return string
local function getPath(dir, library)
	return path.join(dir, metadata.DIR, (library:gsub("[\\/]", "_")) .. ".meta")
end

---@param dir string
---@param library string
---@param info lde.staticlib.Info
---@return boolean isWritten
function metadata.write(dir, library, info)
	const lines = { VERSION, "artifact " .. library }
	for _, object in ipairs(info.objects) do lines[#lines + 1] = "object " .. object end
	for _, lib in ipairs(info.libs) do lines[#lines + 1] = "lib " .. lib end
	for _, libdir in ipairs(info.libdirs or {}) do lines[#lines + 1] = "libdir " .. libdir end
	const file = getPath(dir, library)
	fs.mkdirAll(path.dirname(file))
	return fs.write(file, table.concat(lines, "\n") .. "\n")
end

--- On Windows a virus scanner may hold a new file for a moment. That is not the same as no file: the library would be
--- embedded without need.
---@param file string
---@return string? # nil if there is none.
local function readFile(file)
	for _ = 1, READ_ATTEMPTS do
		const content = fs.read(file)
		if content or not fs.exists(file) then return content end
		if jit.os ~= "Windows" then break end
		system.sleep(READ_WAIT_MILLISECONDS)
	end
	errors.raise("Cannot read " .. file)
end

---@param dir string
---@param library string
---@return lde.staticlib.Info?
function metadata.read(dir, library)
	const content = readFile(getPath(dir, library))
	if not content or content:match("^[^\n]*") ~= VERSION then return nil end
	const objects, libs = {}, {} ---@type string[], string[]
	for kind, value in content:gmatch("([^ \n]+) ([^\n]*)") do
		if kind == "object" then
			objects[#objects + 1] = value
		elseif kind == "lib" then
			libs[#libs + 1] = value
		elseif kind == "libdir" then
			libs[#libs + 1] = "-L" .. value
		end
	end
	return { objects = objects, libs = libs }
end

return metadata

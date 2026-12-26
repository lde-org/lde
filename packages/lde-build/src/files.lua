--- What a build script does with files. All paths are relative to the output directory.
const archive = require("archive")
const fetch = require("fetch")
const fs = require("fs")
const path = require("path")

--- A server which never ends its answer shall not stop the build forever.
const FETCH_SECONDS = 120

---@class lde.build.Files
---@field outDir string
const Files = {}
Files.__index = Files

---@param url string
---@return string
function Files:fetch(url)
	const response, err = fetch(url, { timeout = FETCH_SECONDS })
	if not response then error("failed to fetch " .. url .. ": " .. (err or "unknown error")) end
	if not response.ok then error("failed to fetch " .. url .. ": HTTP " .. response.status) end
	return response.body
end

---@param rel string
---@param content string
function Files:write(rel, content)
	const file = path.join(self.outDir, rel)
	fs.mkdirAll(path.dirname(file))
	assert(fs.write(file, content), "failed to write " .. file)
end

---@param rel string
---@return string
function Files:read(rel)
	const file = path.join(self.outDir, rel)
	return (assert(fs.read(file), "failed to read " .. file))
end

---@param rel string
---@param dest string
function Files:extract(rel, dest)
	const file = path.join(self.outDir, rel)
	const isDone, err = archive.new(file):extract(path.join(self.outDir, dest))
	if not isDone then error("failed to extract " .. file .. ": " .. (err or "unknown error")) end
end

--- A file is replaced at once, as a program may have loaded the library which is there now.
---@param rel string
---@param dest string
function Files:copy(rel, dest)
	const from, to = path.join(self.outDir, rel), path.join(self.outDir, dest)
	fs.mkdirAll(path.dirname(to))
	const isDone = fs.isfile(from) ? fs.copyAtomic(from, to) : fs.copy(from, to)
	if not isDone then error("failed to copy " .. from .. ": copy failed") end
end

---@param rel string
function Files:delete(rel)
	const file = path.join(self.outDir, rel)
	const isDone, err = fs.delete(file)
	if not isDone then error("failed to remove " .. file .. ": " .. (err or "unknown error")) end
end

---@param rel string
---@param dest string
function Files:move(rel, dest)
	const from, to = path.join(self.outDir, rel), path.join(self.outDir, dest)
	fs.mkdirAll(path.dirname(to))
	const isDone, err = fs.move(from, to)
	if not isDone then error("failed to move " .. from .. ": " .. (err or "unknown error")) end
end

---@param rel string
---@return boolean
function Files:exists(rel)
	return fs.exists(path.join(self.outDir, rel))
end

--- All files below a directory. `*` and `?` stop at a separator, `**` does not.
---@param rel string
---@param glob string? # For the paths relative to `rel`.
---@return string[] files # Relative to the output directory, in no order.
function Files:scan(rel, glob)
	const root = path.normalize(rel)
	const dir = path.join(self.outDir, root)
	if not fs.isdir(dir) then return {} end

	const pattern = fs.globToPattern(glob or "**")
	-- "**/*.c" also means the files of the directory itself.
	const ownPattern = glob and glob:sub(1, 3) == "**/" and fs.globToPattern(glob:sub(4)) or pattern
	const prefix = root == "." and "" or root .. path.separator
	const files = {} ---@type string[]
	for file in fs.scan(dir, "**") do
		const name = file:gsub("\\", "/")
		if name:find(pattern) or name:find(ownPattern) then files[#files + 1] = prefix .. file end
	end
	return files
end

return Files

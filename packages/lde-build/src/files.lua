--- What a build script does with files. Paths are relative to the output directory. It cannot leave that, except to its
--- cache, and to read its package and its dependencies.
const archive = require("archive")
const fetch = require("fetch")
const fs = require("fs")
const path = require("path")

const retry = require("util.retry")
const system = require("util.system")

--- A server which never ends its answer shall not stop the build forever.
const FETCH_SECONDS = 120

const MOVE_ATTEMPTS, MOVE_WAIT_MILLISECONDS = 250, 20

--- On Windows a virus scanner may hold what is new for a moment, which can not be renamed then.
---@param from string
---@param to string
---@return string? err
local function move(from, to)
	for attempt = 1, MOVE_ATTEMPTS do
		const isDone, err = fs.move(from, to)
		if isDone then return nil end
		if jit.os ~= "Windows" or attempt == MOVE_ATTEMPTS then return err or "unknown error" end
		system.sleep(MOVE_WAIT_MILLISECONDS)
	end
end

---@class lde.build.Files
---@field outDir string
---@field places lde.build.Places
---@field usage lde.build.Usage
const Files = {}
Files.__index = Files

--- Asks again if there is no answer, or one which says that it is the server's fault. A 404 stays one.
---@param url string
---@return fetch.Response? response
---@return string? err
local function request(url)
	local failures = 0
	while true do
		const response, err = fetch(url, { timeout = FETCH_SECONDS })
		if response?.ok then return response end
		failures += 1
		const wait = retry.getWait(failures, response?.status)
		if not wait then return response, err end
		system.sleep(wait)
	end
end

---@param url string
---@return string
function Files:fetch(url)
	-- Anything else could be changed on the way, or is on this machine.
	if type(url) ~= "string" or not url:find("^https://") then error("build:fetch only takes https URLs: " .. tostring(url), 0) end
	const response, err = request(url)
	if not response then error("failed to fetch " .. url .. ": " .. (err or "unknown error")) end
	if not response.ok then error("failed to fetch " .. url .. ": HTTP " .. response.status) end
	if not response.url:find("^https://") then error("failed to fetch " .. url .. ": it leads to " .. response.url, 0) end
	return response.body
end

---@param rel string
---@param content string
function Files:write(rel, content)
	const file = self.places:toWrite(rel)
	fs.mkdirAll(path.dirname(file))
	assert(fs.write(file, content), "failed to write " .. file)
end

---@param rel string
---@return string
function Files:read(rel)
	const file = self.places:toRead(rel)
	self.usage:file(file)
	return (assert(fs.read(file), "failed to read " .. file))
end

---@param rel string
---@param dest string
function Files:extract(rel, dest)
	const file, dir = self.places:toRead(rel), self.places:toWrite(dest)
	fs.mkdirAll(dir)
	self.usage:file(file)
	const entries, err = archive.new(assert(fs.read(file), "failed to read " .. file)):_decode()
	if not entries then error("failed to extract " .. file .. ": " .. (err or "unknown error")) end
	-- Each on its own, as an archive may name any place.
	for name, entry in pairs(entries) do
		const target = self.places:toWrite(path.join(dir, name))
		fs.mkdirAll(entry.dir and target or path.dirname(target))
		if not entry.dir then assert(fs.write(target, entry.content or ""), "failed to write " .. target) end
		const permissions = (tonumber(entry.mode) or 0) % 512
		if not entry.dir and jit.os ~= "Windows" and permissions > 0 then fs.chmod(target, permissions) end
	end
end

--- A file is replaced at once, as a program may have loaded the library which is there now.
---@param rel string
---@param dest string
function Files:copy(rel, dest)
	const from, to = self.places:toRead(rel), self.places:toWrite(dest)
	fs.mkdirAll(path.dirname(to))
	if fs.isdir(from) then self.usage:tree(from) else self.usage:file(from) end
	const isDone = fs.isfile(from) ? fs.copyAtomic(from, to) : fs.copy(from, to)
	if not isDone then error("failed to copy " .. from .. ": copy failed") end
end

---@param rel string
function Files:delete(rel)
	const file = self.places:toRemove(rel)
	const isDone, err = fs.delete(file)
	if not isDone then error("failed to remove " .. file .. ": " .. (err or "unknown error")) end
end

---@param rel string
---@param dest string
function Files:move(rel, dest)
	const from, to = self.places:toRemove(rel), self.places:toRemove(dest)
	fs.mkdirAll(path.dirname(to))
	const err = move(from, to)
	if err then error("failed to move " .. from .. ": " .. err) end
end

---@param rel string
---@return boolean
function Files:exists(rel)
	const file = self.places:toRead(rel)
	self.usage:file(file)
	return fs.exists(file)
end

--- All files below a directory. `*` and `?` stop at a separator, `**` does not.
---@param rel string
---@param glob string? # For the paths relative to `rel`.
---@return string[] files # Relative to the output directory, in no order.
function Files:scan(rel, glob)
	const root = path.normalize(rel)
	const dir = self.places:toRead(root)
	self.usage:list(dir)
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

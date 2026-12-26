const fs = require("fs")
const path = require("path")
const util = require("util")

const Archive = util.lazy(|| -> require("archive"))

--- Whether a name in an archive leads out of the directory it is unpacked to.
---@param name string
---@return boolean
local function isOutside(name)
	if name:find("^[/\\]") or jit.os == "Windows" and name:find(":", 1, true) then return true end
	return ("/" .. name:gsub("\\", "/") .. "/"):find("/../", 1, true) ~= nil
end

--- An error page of a server is not an archive.
---@param content string
---@return boolean
local function isArchive(content)
	const start = content:sub(1, 2)
	return start == "PK" or start == "\31\139" or content:sub(258, 262) == "ustar"
end

---@param dir string
---@param name string
---@param entry Archive.Entry
---@return boolean isDone
local function write(dir, name, entry)
	const target = path.join(dir, name)
	if entry.dir then
		fs.mkdirAll(target)
		return true
	end

	fs.mkdirAll(path.dirname(target))
	if not fs.write(target, entry.content or "") then return false end
	const permissions = (tonumber(entry.mode) or 0) % 512
	if jit.os ~= "Windows" and permissions > 0 then fs.chmod(target, permissions) end
	return true
end

--- Unpacks a zip, tar or tar.gz file. Links in it are left out.
---@param content string
---@param dir string
---@param isStripped boolean # Without the directory that everything in the archive is in.
---@return boolean? isDone
---@return string? err
local function unpack(content, dir, isStripped)
	if not isArchive(content) then return nil, "it is not a zip or tar.gz file" end
	const entries, err = Archive().new(content):_decode()
	if not entries then return nil, err end
	if next(entries) == nil then return nil, "it is empty" end

	for name in pairs(entries) do
		if isOutside(name) then return nil, "it wants to write outside of its directory: " .. name end
	end
	for name, entry in pairs(entries) do
		const clean = name:gsub("^%./", "")
		const inner = isStripped and clean:match("^[^/]*/(.*)$") or clean
		if inner ~= "" and not write(dir, inner, entry) then return nil, "failed to write " .. path.join(dir, inner) end
	end
	return true
end

return unpack

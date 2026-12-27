const fs = require("fs")
const path = require("path")
const process = require("process")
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

const OTHERS = { "^BZh%d", "^\2537zXZ%z", "^\40\181\47\253" } ---@type string[]

--- For bzip2, xz and zstd, of which only old rocks have some. Every system has a `tar`, and it stays in the directory, too.
---@param content string
---@param dir string
---@param isStripped boolean
---@return boolean? isDone
---@return string? err
local function unpackWithTar(content, dir, isStripped)
	const file = path.join(dir, ".lde-archive")
	fs.mkdirAll(dir)
	if not fs.write(file, content) then return nil, "failed to write " .. file end
	const args = { "-xf", file, "-C", dir }
	if isStripped then args[#args + 1] = "--strip-components=1" end
	const code, _, err = process.exec("tar", args)
	fs.delete(file)
	return code == 0 or nil, code ~= 0 and "tar cannot unpack it: " .. (err or "") or nil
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
	-- Some archives have files which not even their owner may read.
	if jit.os ~= "Windows" and permissions > 0 then fs.chmod(target, bit.bor(permissions, 0x180)) end
	return true
end

--- Unpacks an archive. Links in a zip, tar or tar.gz are left out.
---@param content string
---@param dir string
---@param isStripped boolean # Without the directory that everything in the archive is in.
---@return boolean? isDone
---@return string? err
local function unpack(content, dir, isStripped)
	for _, start in ipairs(OTHERS) do
		if content:find(start) then return unpackWithTar(content, dir, isStripped) end
	end
	if not isArchive(content) then return nil, "it is not an archive" end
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

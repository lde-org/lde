--- Finds and reads a rockspec.
const fs = require("fs")
const path = require("path")
const util = require("util")

const rocks = require("lde-core.fetch.rocks")

const curl = util.lazy(|| -> require("curl-sys"))

const source = {}

---@param dir string
---@return string?
function source.find(dir)
	const entries = fs.isdir(dir) and fs.readdir(dir)
	if not entries then return nil end
	for entry in entries do
		if entry.type == "file" and entry.name:match("%.rockspec$") then return path.join(dir, entry.name) end
	end
	return nil
end

---@param url string
---@return string? text
---@return string? err
local function fetch(url)
	const cached = rocks.rockspecCacheFile(url)
	const text = fs.read(cached)
	if text then return text end
	const response, err = curl().get(url)
	if not response then return nil, "Could not fetch rockspec: " .. url .. ": " .. (err or "") end
	fs.write(cached, response.body)
	return response.body
end

---@param dir string
---@param rockspec string? # File or URL. By default the one in the directory.
---@return string? text
---@return string? err
function source.read(dir, rockspec)
	if rockspec and rockspec:match("^https?://") then return fetch(rockspec) end
	const file = rockspec and (path.isAbsolute(rockspec) and rockspec or path.join(dir, rockspec)) or source.find(dir)
	if not file then return nil, "No rockspec found in directory: " .. dir end
	const text = fs.read(file)
	if not text then return nil, "Could not read rockspec: " .. file end
	return text
end

return source

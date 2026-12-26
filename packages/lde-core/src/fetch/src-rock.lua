--- What a .src.rock looks like once it was unpacked: a rockspec, and next to it the source, as a directory or as
--- an archive.
const fs = require("fs")
const path = require("path")

const cache = require("lde-core.fetch.cache")
const unpack = require("lde-core.fetch.unpack")

const srcRock = {}

--- The archive in the rock is unpacked beside itself.
---@param file string
---@return string? dir
---@return string? err
local function unpackSource(file)
	const dir = file:gsub("%.tar%.[gbx]z2?$", ""):gsub("%.zip$", "")
	if cache.isComplete(dir) then return dir end
	const content = fs.read(file)
	if not content then return nil, "Failed to read " .. file end
	const isDone, err = cache.create(dir, |staged| -> unpack(content, staged, true))
	if not isDone then return nil, "Failed to extract " .. file .. ": " .. (err or "unknown error") end
	return dir
end

---@param archiveDir string
---@return string? srcDir
---@return string? rockspecPath
---@return string? err
function srcRock.materialize(archiveDir)
	local rockspec, dir, nested ---@type string?, string?, string?
	for entry in fs.readdir(archiveDir) or function() end do
		const file = path.join(archiveDir, entry.name)
		if entry.type == "dir" then
			-- target/ is there if the rock itself is the source, and was built.
			if entry.name ~= "target" and not dir then dir = file end
		elseif entry.name:match("%.rockspec$") then
			rockspec = file
		elseif entry.name:match("%.zip$") or entry.name:match("%.tar%.[gbx]z2?$") then
			nested = file
		end
	end
	if not rockspec then return nil, nil, "No rockspec found in src rock" end

	if nested then
		const source, err = unpackSource(nested)
		if not source then return nil, nil, err end
		return source, rockspec
	end
	return dir or archiveDir, rockspec
end

return srcRock

--- What a .src.rock looks like once it was unpacked: a rockspec, and next to it the source, as a directory or as
--- an archive.
const fs = require("fs")
const path = require("path")

const cache = require("lde-core.fetch.cache")
const unpack = require("lde-core.fetch.unpack")

--- `LIST` is only there if the rock was installed before it was packed.
const srcRock = { LIST = "rock_manifest" }

--- The archive in the rock is unpacked beside itself.
---@param file string
---@return string? dir
---@return string? err
local function unpackSource(file)
	const dir = file:gsub("%.tar%.[gbx]z2?$", ""):gsub("%.zip$", "")
	if cache.isComplete(dir) then return dir end
	const content = fs.read(file)
	if not content then return nil, "Failed to read " .. file end
	const isDone, err = cache.create(dir, function(staged)
		-- One directory with everything in it is not a part of the source. Several are.
		const all = path.join(staged, ".unpacked")
		const isUnpacked, unpackError = unpack(content, all, false)
		if not isUnpacked then return nil, unpackError end
		const entries = {} ---@type fs.DirEntry[]
		for entry in fs.readdir(all) or || -> nil do
			if entry.name ~= "__MACOSX" then entries[#entries + 1] = entry end
		end
		local only = #entries == 1 and entries[1].type == "dir" and path.join(all, entries[1].name) or all
		-- There may be other files beside the one with its name.
		const named = path.join(all, path.basename(dir))
		local hasOthers = false
		for _, entry in ipairs(entries) do hasOthers = hasOthers or entry.type == "dir" and entry.name ~= path.basename(dir) end
		if fs.isdir(named) and not hasOthers then only = named end
		for entry in fs.readdir(only) or || -> nil do
			if not fs.move(path.join(only, entry.name), path.join(staged, entry.name)) then return nil, "failed to move " .. entry.name end
		end
		fs.rmdir(all)
		return true
	end)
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

	-- It is installed already, so the directories are not its source.
	if fs.exists(path.join(archiveDir, srcRock.LIST)) then return archiveDir, rockspec end
	if nested then
		const source, err = unpackSource(nested)
		if not source then return nil, nil, err end
		return source, rockspec
	end
	return dir or archiveDir, rockspec
end

return srcRock

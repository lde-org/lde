--- What a .src.rock looks like once it was extracted to the cache.
const fs = require("fs")
const path = require("path")
const util = require("util")
const uniqueSuffix = require("util.system").uniqueSuffix

const Archive = util.lazy(|| -> require("archive"))

const unpacked = {}

--- Removes a cache directory without ever exposing a half-deleted tree to another
--- process: the recursive delete happens on a private name after an atomic rename.
--- Readers then see either the old tree or none at all, so a concurrent run can
--- re-materialize instead of scanning a partially emptied directory (which is how
--- "No rockspec found in src rock" happens).
---@param dir string
function unpacked.retire(dir)
	if not fs.isdir(dir) then return end
	const retired = dir .. ".retired-" .. uniqueSuffix()
	if fs.move(dir, retired) then
		fs.rmdir(retired)
		return
	end
	-- A reader holds it open (Windows) or the rename crossed devices. Deleting the
	-- tree in place here is what makes readers fail with "No rockspec found in src
	-- rock", so leave it: the caller re-materializes and reports loudly instead.
end

--- A .src.rock holds the rockspec plus either an unpacked tree or a nested archive; the nested archive is authoritative and extracted over stray subdirs from interrupted runs.
---@param archiveDir string # extracted .src.rock directory
---@return string? srcDir # directory to open the package from
---@return string? rockspecPath
---@return string? err
function unpacked.materialize(archiveDir)
	local rockspecPath, srcDir, nestedArchive
	local iter = fs.readdir(archiveDir)
	if iter then
		for entry in iter do
			if entry.type == "file" and entry.name:match("%.rockspec$") then
				rockspecPath = path.join(archiveDir, entry.name)
			elseif entry.type == "dir" and not srcDir then
				srcDir = path.join(archiveDir, entry.name)
			elseif entry.type == "file" and (entry.name:match("%.zip$") or entry.name:match("%.tar%.[gbx]z2?$")) then
				nestedArchive = path.join(archiveDir, entry.name)
			end
		end
	end
	if not rockspecPath then
		return nil, nil, "No rockspec found in src rock"
	end

	if nestedArchive then
		local dir = nestedArchive:gsub("%.tar%.[gbx]z2?$", ""):gsub("%.zip$", "")
		-- Extract into a temp dir and move it in: an interrupted extract must not
		-- leave a tree that later runs trust (same rule as the archive cache).
		const marker = path.join(dir, ".lde-complete")
		-- Extract into a temp dir and move it in: an interrupted extract must not
		-- leave a tree that later runs trust. A dir already in place is adopted
		-- (same rule as the archive cache) rather than deleted, which would race
		-- with a process extracting it right now.
		if fs.isdir(dir) and not fs.exists(marker) then fs.write(marker, "") end
		if not fs.isdir(dir) then
			const tmpDir = dir .. ".tmp" .. uniqueSuffix()
			const ok2, err2 = Archive().new(nestedArchive):extract(tmpDir, { stripComponents = true })
			if not ok2 then
				fs.rmdir(tmpDir)
				return nil, nil, "Failed to extract nested archive in src rock: " .. (err2 or "")
			end
			if not fs.move(tmpDir, dir) then
				fs.rmdir(tmpDir)
				if not fs.isdir(dir) then
					return nil, nil, "Failed to move nested archive into " .. dir
				end
			end
			fs.write(marker, "")
		end
		srcDir = dir
	end

	return srcDir or archiveDir, rockspecPath, nil
end

return unpacked

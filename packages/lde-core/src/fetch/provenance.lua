--- Remembers from where the directories in the cache were filled, as their names do not say it.
---@class lde.fetch.Provenance
---@field git string?
---@field commit string?
---@field archive string?
---@field sha256 string?
---@field rockspec string? # The URL of the one that names it.
---@field file string? # The archive, if nobody said what its hash is.

const sources = {} ---@type table<string, lde.fetch.Provenance> # By directory.

const provenance = {}

---@param dir string
---@param source lde.fetch.Provenance
function provenance.note(dir, source) sources[dir] = source end

--- What a directory is from, or the one it is in.
---@param dir string
---@return lde.fetch.Provenance?
---@return string below # Where it is in there, with "/".
function provenance.find(dir)
	local best ---@type string?
	for noted in pairs(sources) do
		const isIn = dir == noted or dir:sub(1, #noted) == noted and dir:sub(#noted + 1, #noted + 1):find("[/\\]") ~= nil
		if isIn and (not best or #noted > #best) then best = noted end
	end
	if not best then return nil, "" end
	return sources[best], (dir:sub(#best + 1):gsub("\\", "/"))
end

return provenance

const MAX_EDITS = 2

--- How many letters have to be added, removed or replaced to get from one word to the other.
---@param from string
---@param to string
---@return integer
local function editDistance(from, to)
	local previous = {} ---@type integer[]
	for column = 0, #to do previous[column] = column end
	for row = 1, #from do
		const current = { [0] = row } ---@type integer[]
		for column = 1, #to do
			const cost = from:byte(row) == to:byte(column) and 0 or 1
			current[column] = math.min(assert(previous[column]) + 1, assert(current[column - 1]) + 1,
				assert(previous[column - 1]) + cost)
		end
		previous = current
	end
	return assert(previous[#to])
end

--- What somebody meant who typed a name that does not exist: a longer one, or one with other letters.
---@param name string
---@param candidates string[]
---@return string? hint
local function suggest(name, candidates)
	const longer = {} ---@type string[]
	local best, bestDistance = nil, math.min(MAX_EDITS, #name) + 1
	for _, candidate in ipairs(candidates) do
		if candidate:sub(1, #name) == name then longer[#longer + 1] = candidate end
		const distance = editDistance(name, candidate)
		if distance < bestDistance then best, bestDistance = candidate, distance end
	end

	if #longer > 1 then return "Did you mean one of: `" .. table.concat(longer, "`, `") .. "`?" end
	best = longer[1] or best
	return best and "Did you mean `" .. best .. "`?" or nil
end

return suggest

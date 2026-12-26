--- What lde builds for. `lde compile --target` sets it, and the compiler, the feature flags and the stamps of
--- builds ask here.
const target = {}

local current ---@type sea.Target?

---@param value sea.Target? # nil is this machine.
function target.set(value)
	current = value
end

---@return sea.Target? # nil is this machine.
function target.get()
	return current
end

--- For stamps: what was built for one target is no use for another.
---@return string
function target.getKey()
	return current ? current.name : ""
end

return target

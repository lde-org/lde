--- Small things that every package of lde may need.
const rapidhash = require("rapidhash")

const util = {}

--- Removes the indentation which all lines have.
---@param text string
---@return string
function util.dedent(text)
	local indent ---@type integer?
	for spaces in ("\n" .. text):gmatch("\n([ \t]*)[^%s]") do
		indent = math.min(indent or #spaces, #spaces)
	end
	if not indent or indent == 0 then return text end
	const dedented = ("\n" .. text):gsub("\n" .. ("[ \t]"):rep(indent), "\n")
	return (dedented:sub(2):gsub("%s+$", ""))
end

--- A fast hash, to notice changes. It protects from nobody: that is what `util.sha256` is for.
---@param content string
---@param seed integer? # Another one gives a hash which has nothing to do with the first.
---@return string
function util.hash(content, seed)
	return rapidhash.hex(content, seed)
end

--- Makes a value the first time it is asked for. Modules which take long to load are loaded like this.
---@generic T
---@param factory fun(): T
---@return fun(): T
function util.lazy(factory)
	local value
	return function()
		if value == nil then value = factory() end
		return value
	end
end

return util

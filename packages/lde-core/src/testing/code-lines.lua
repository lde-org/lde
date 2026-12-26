--- Finds the lines of a file which have code, by looking at its bytecode: a hook can only see those.
const jitUtil = require("jit.util")

---@param source string
---@return integer[] lines # In no order. Empty if it cannot be compiled.
local function findCodeLines(source)
	const chunk = loadstring((source:gsub("^#[^\n]*", "")), "=source")
	if not chunk then return {} end
	const lines, isKnown = {}, {} ---@type integer[], table<integer, true>
	-- Prototypes of the functions inside as well, which jit.util takes like functions.
	const pending = { chunk } ---@type function[]
	while #pending > 0 do
		const code = assert(table.remove(pending))
		const info = jitUtil.funcinfo(code) --[[@as jit.funcinfo.lua]]
		-- The last instruction of a function is the return at its `end`. All of the code before may have returned.
		const last = info.linedefined > 0 and info.bytecodes - 2 or info.bytecodes - 1
		for position = 1, last do
			const line = (jitUtil.funcinfo(code, position) --[[@as jit.funcinfo.lua]]).currentline
			if not isKnown[line] then
				isKnown[line] = true
				lines[#lines + 1] = line
			end
		end
		for index = 1, info.gcconsts do
			const constant = jitUtil.funck(code, -index) --[[@as unknown]]
			-- lye knows no "proto".
			if tostring(constant):find("^proto") then pending[#pending + 1] = constant --[[@as function]] end
		end
	end
	return lines
end

return findCodeLines

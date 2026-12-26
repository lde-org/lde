--- The web: WebAssembly object files.
const sea = require("sea")

const errors = require("lde-core.base.error")

---@param view lde.library.View
---@return lde.library.Exports
local function read(view)
	const signatures, err = sea.readWasmSymbols(view.data)
	if not signatures then errors.raise(err) end
	const exports = {} ---@type lde.library.Exports
	for name, signature in pairs(signatures) do exports[name] = signature == "data" and "data" or "func" end
	return exports
end

---@type lde.library.Format
return { magic = "\0asm", read = read }

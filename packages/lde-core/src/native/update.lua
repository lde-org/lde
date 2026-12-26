--- Brings everything up to date which lde has downloaded to build programs. What is not there stays away.
const builder = require("lde-core.native.builder")
const mingw = require("lde-core.native.mingw")
const wasmcc = require("lde-core.native.wasmcc")

---@return string[] updated # What was replaced.
local function update()
	const updated = builder.get():updateLuajit()
	if mingw.isInstalled() and mingw.ensureMingw(0) then updated[#updated + 1] = "the C compiler" end
	if wasmcc.isInstalled() and wasmcc.install(0) then updated[#updated + 1] = "the WebAssembly compiler" end
	return updated
end

return update

--- Starts the download of LuaJIT as soon as it is known that something has to be compiled. Otherwise the first build
--- would wait for all of it.
const builder = require("lde-core.native.builder")
const target = require("lde-core.base.target")

local hasStarted = false

---@param batch fetch.Batch
return function(batch)
	if hasStarted then return end
	hasStarted = true
	-- Whoever needs it tells what is wrong.
	pcall(function() builder.get():prefetchLuajit(batch, target.get()) end)
end

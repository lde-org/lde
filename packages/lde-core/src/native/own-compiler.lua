--- The C compiler a person chose. `CC` is the one for this machine, as everywhere else. It says nothing about other
--- machines, for which there are variables like `CC_windows_x86_64`.
const env = require("env")

const errors = require("lde-core.base.error")

--- Read before any build starts, as each build has a CC of its own.
const host = env.var("CC")

---@param target sea.Target?
---@return string
local function getVariable(target)
	return target and "CC_" .. target.name:gsub("%W", "_") or "CC"
end

const ownCompiler = { getVariable = getVariable }

---@param target sea.Target? # nil is this machine.
---@return string? compiler
function ownCompiler.find(target)
	const value = target and env.var(getVariable(target)) or not target and host or nil
	if not value or value == "" then return nil end
	if value:find("%s%-") then
		errors.raise(getVariable(target) .. " has to be the name or path of a compiler, without options: " .. value)
	end
	return value
end

return ownCompiler

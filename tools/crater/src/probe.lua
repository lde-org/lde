--- Runs in both installations, so it is plain Lua of 5.1: loads one module, and says what is in it.
return [==[
local name = ...
os.exit = function(code) error("called os.exit(" .. tostring(code) .. ")", 0) end
local ok, value = pcall(require, name)
if not ok then
	io.write("\nCRATER ERROR ", (tostring(value):gsub("%s+", " ")), "\n")
	return
end
local shape = { type(value) }
if type(value) == "table" then
	for key, field in next, value do shape[#shape + 1] = tostring(type(key) == "string" and key or type(key)) .. ":" .. type(field) end
	table.sort(shape, function(one, other) return one < other end)
end
io.write("\nCRATER OK ", (table.concat(shape, " "):gsub("%c", "?")), "\n")
]==]

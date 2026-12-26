--- On Windows, a program gets its arguments as one text, and takes it apart itself.

--- As the C runtime reads it: a backslash only counts before a quote.
---@param arg string
---@return string
local function quote(arg)
	if arg ~= "" and not arg:find('[ \t"]') then return arg end
	return '"' .. arg:gsub('(\\*)"', '%1%1\\"'):gsub("(\\+)$", "%1%1") .. '"'
end

---@param program string
---@param args string[]
---@return string
return function(program, args)
	-- cmd.exe has rules of its own, and takes the command as it is.
	if program == "cmd" then return "cmd " .. table.concat(args, " ") end
	const parts = { quote(program) }
	for _, arg in ipairs(args) do parts[#parts + 1] = quote(arg) end
	return table.concat(parts, " ")
end

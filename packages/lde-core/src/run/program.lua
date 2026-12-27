--- Tells Lua files from other programs. A rock can install a compiled program, or a script for another interpreter.

--- What a file of each kind starts with: ELF, Windows, and macOS with its byte orders and with several processors.
const BINARY = {
	"\127ELF", "MZ", "\xFE\xED\xFA\xCE", "\xFE\xED\xFA\xCF", "\xCE\xFA\xED\xFE", "\xCF\xFA\xED\xFE", "\xCA\xFE\xBA\xBE",
}

---@param file string
---@return boolean isLua # Also if it cannot be read: running it says why.
local function isLuaProgram(file)
	const handle = io.open(file, "rb")
	const head = handle and handle:read(128) or ""
	if handle then handle:close() end

	for _, signature in ipairs(BINARY) do
		if head:sub(1, #signature) == signature then return false end
	end
	-- `lua5.1`, `luajit` and `env lua` are lde as well, so that the program finds the modules of its package.
	const interpreter = head:match("^#![^\r\n]-([^/%s]+)[ \t]*[\r\n]")
	-- On Windows a makefile which writes $(LUA) there names lde itself.
	return not interpreter or interpreter:match("^lua") ~= nil or interpreter:match("^lde") ~= nil
end

return isLuaProgram

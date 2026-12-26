--- Opens a page in the user's browser, without a shell.
const process = require("process")

--- What to try, by the name of the system. In Linux there are several, and WSL has its own.
const COMMANDS = {
	Windows = { { "cmd", "/c", "start", "" } },
	OSX = { { "open" } },
	Linux = {
		{ "xdg-open" }, { "gio", "open" }, { "sensible-browser" }, { "x-www-browser" }, { "wslview" },
		{ "cmd.exe", "/c", "start", "" },
	},
} ---@type table<string, string[][]>

---@param url string
---@return boolean isOpened
local function open(url)
	for _, command in ipairs(COMMANDS[jit.os] or assert(COMMANDS.Linux)) do
		const args = { unpack(command, 2) }
		args[#args + 1] = url
		const child = process.spawn(assert(command[1]), args, { stdout = "null", stderr = "null" })
		if child and child:wait() == 0 then return true end
	end
	return false
end

return open

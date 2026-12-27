--- The compilers of macOS. What is in /usr/bin are only stubs, which ask Xcode each time where the real ones are. Locked in,
--- they cannot: they take longer then, and write warnings, which some builds take for an error of the compiler.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const util = require("util")

const apple = {}

---@param program string
---@param argument string
---@return string?
local function ask(program, argument)
	const code, output = process.exec(program, { argument })
	const answer = code == 0 and output and output:match("^%s*(.-)%s*$") or ""
	return answer ~= "" and answer or nil
end

--- The headers and libraries of the system. nil if there are none, or on another system.
apple.getSdk = util.lazy(function() ---@return string?
	if jit.os ~= "OSX" then return nil end
	return env.var("SDKROOT") or ask("xcrun", "--show-sdk-path")
end)

const getDirs = util.lazy(function() ---@return string[]
	const found = {} ---@type string[]
	const developer = jit.os == "OSX" and apple.getSdk() and ask("xcode-select", "-p")
	if not developer then return found end
	for _, place in ipairs({ "Toolchains/XcodeDefault.xctoolchain/usr/bin", "usr/bin" }) do
		const dir = path.join(developer, place)
		if fs.isdir(dir) then found[#found + 1] = dir end
	end
	return found
end)

--- PATH, with the real ones before the stubs. Another compiler, which the user has put before those, stays the first.
---@return string
function apple.getSearchPath()
	const searchPath = env.var("PATH") or ""
	const found = getDirs()
	if #found == 0 then return searchPath end
	const places = {} ---@type string[]
	for dir in searchPath:gmatch("[^:]+") do
		if dir == "/usr/bin" then places[#places + 1] = table.concat(found, ":") end
		places[#places + 1] = dir
	end
	return table.concat(places, ":")
end

return apple

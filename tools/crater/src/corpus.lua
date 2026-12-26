--- The most popular packages of luarocks.org, in rocks.txt: a name and its downloads on each line.
const fs = require("fs")
const process = require("process")

const FILE = "rocks.txt"
const ADDRESS = "https://luarocks.org/m/root?page="

--- They only work in another program, and luarocks.org has more than a thousand of them. What needs OpenResty is not in
--- here, as much of that loads without it.
const NEOVIM = { "%.nvim$", "^nvim", "^neovim", "^vim%-", "^tree%-sitter%-", "^neorg", "^neotest", "^rocks%-", "^telescope", "^nui", "^nlua$", "^lz%.n" }
const NEOVIM_USERS = { neorocks = true }

const corpus = {}

---@class crater.Rock
---@field name string
---@field downloads integer

---@return crater.Rock[]
function corpus.read()
	const rocks = {} ---@type crater.Rock[]
	for name, downloads in assert(fs.read(FILE), FILE .. " is missing"):gmatch("(%S+)\t(%d+)") do
		rocks[#rocks + 1] = { name = name, downloads = tonumber(downloads) or 0 }
	end
	return rocks
end

---@param name string
---@param user string
---@return boolean
local function isForNeovim(name, user)
	for _, pattern in ipairs(NEOVIM) do
		if name:find(pattern) then return true end
	end
	return NEOVIM_USERS[user] == true
end

--- Reads all pages with packages again, and keeps the most popular ones.
---@param count integer
function corpus.update(count)
	const rocks, isKnown = {}, {} ---@type crater.Rock[], table<string, true>
	for page = 1, math.huge do
		const code, text = process.exec("curl", { "-fsSL", "--retry", "3", "-A", "lde-crater (https://lde.sh)", ADDRESS .. page })
		if code ~= 0 or not text then error("cannot read page " .. page .. " of luarocks.org") end
		local hasNew = false
		for user, name, rest in text:gmatch('<a [^>]*href="/modules/([^/"]+)/([^/"]+)"(.-)</li>') do
			const downloads = rest:match('title="([%d,]+)" class="value"')
			if downloads and not isKnown[name] then
				isKnown[name], hasNew = true, true
				if not isForNeovim(name, user) then rocks[#rocks + 1] = { name = name, downloads = tonumber((downloads:gsub(",", ""))) or 0 } end
			end
		end
		if not hasNew then break end
		io.stderr:write("\rpage ", tostring(page), ", ", tostring(#rocks), " packages")
	end
	io.stderr:write("\n")
	table.sort(rocks, |one, other| -> one.downloads > other.downloads or one.downloads == other.downloads and one.name < other.name)
	const lines = {} ---@type string[]
	for index = 1, math.min(count, #rocks) do
		const rock = assert(rocks[index])
		lines[index] = rock.name .. "\t" .. rock.downloads .. "\n"
	end
	assert(fs.write(FILE, table.concat(lines)))
end

return corpus

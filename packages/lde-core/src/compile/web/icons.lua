--- The icons of a web app. Their sizes are in the files.
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")

---@class lde.webapp.Icon
---@field file string # A PNG or an SVG, relative to the package.
---@field purpose string? # "maskable": the system cuts it to its shape, so all that matters is in the middle.

---@class lde.webapp.IconFile
---@field name string # Beside the page.
---@field content string
---@field size integer? # Of its sides. An SVG has any.
---@field sizes string # As HTML wants it.
---@field type string
---@field purpose string?

const icons = {}

---@param bytes string
---@param at integer
---@return integer
local function readInteger(bytes, at)
	const a, b, c, d = bytes:byte(at, at + 3)
	return ((a * 256 + b) * 256 + c) * 256 + d
end

---@param icon lde.webapp.Icon
---@param dir string
---@return lde.webapp.IconFile
local function read(icon, dir)
	const content = fs.read(path.join(dir, icon.file))
	if not content then errors.raise("Could not read file: " .. path.join(dir, icon.file)) end
	const base = "icon" .. (icon.purpose and "-" .. icon.purpose:gsub("%W+", "-") or "")
	if content:sub(1, 8) == "\137PNG\r\n\26\n" then
		const width, height = readInteger(content, 17), readInteger(content, 21)
		if width ~= height then
			errors.raise(("web.icon: %s has to be square, but is %dx%d"):format(icon.file, width, height))
		end
		return {
			name = base .. "-" .. width .. ".png", content = content, size = width, sizes = width .. "x" .. width,
			type = "image/png", purpose = icon.purpose,
		}
	end
	if not content:find("<svg", 1, true) then errors.raise("web.icon: " .. icon.file .. " is neither a PNG nor an SVG") end
	return { name = base .. ".svg", content = content, sizes = "any", type = "image/svg+xml", purpose = icon.purpose }
end

---@param list string | (string | lde.webapp.Icon)[] | nil
---@param dir string # Of the package.
---@return lde.webapp.IconFile[]
function icons.read(list, dir)
	const found, isKnown = {}, {} ---@type lde.webapp.IconFile[], table<string, true>
	const entries = type(list) == "string" and { list } or list or {} ---@type (string | lde.webapp.Icon)[]
	for index, entry in ipairs(entries) do
		const icon = type(entry) == "string" and { file = entry } or entry --[[@as lde.webapp.Icon]]
		const file = read(icon, dir)
		if isKnown[file.name] then errors.raise("web.icon: " .. icon.file .. " has the size and purpose of an icon before it") end
		isKnown[file.name] = true
		found[index] = file
	end
	return found
end

--- The one for an iPhone, which shows what is clear as black and cuts an icon to its shape: one made for that is better.
---@param list lde.webapp.IconFile[]
---@return lde.webapp.IconFile?
function icons.findLargest(list)
	local largest ---@type lde.webapp.IconFile?
	---@param icon lde.webapp.IconFile
	---@return number
	local function rank(icon) return (icon.purpose and 1e6 or 0) + (icon.size or 0) end
	for _, icon in ipairs(list) do
		if icon.size and (not largest or rank(icon) > rank(largest)) then largest = icon end
	end
	return largest
end

return icons

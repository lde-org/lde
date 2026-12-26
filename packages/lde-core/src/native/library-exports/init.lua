--- Finds out what a library exports, from the file itself: not every system has a program for this.
const fs = require("fs")

const errors = require("lde-core.base.error")
const View = require("lde-core.native.library-exports.view")

---@alias lde.library.Kind "func" | "data"
---@alias lde.library.Exports table<string, lde.library.Kind>

---@interface lde.library.Format
---@field magic string # What each file of this format starts with.
---@field read fun(view: lde.library.View): lde.library.Exports # Raises if the file is broken.

---@type lde.library.Format[]
const FORMATS = {
	require("lde-core.native.library-exports.elf"),
	require("lde-core.native.library-exports.pe"),
	require("lde-core.native.library-exports.macho"),
	require("lde-core.native.library-exports.wasm"),
}

const libraryExports = {}

---@param file string
---@return lde.library.Exports?
---@return string? err
function libraryExports.exports(file)
	const data = fs.read(file)
	if not data then return nil, "could not read " .. file end
	for _, format in ipairs(FORMATS) do
		if data:sub(1, #format.magic) == format.magic then
			const isRead, result = pcall(format.read, View.new(data))
			if isRead then return result end
			if errors.isKnown(result) then return nil, errors.message(result) end
			error(result, 0)
		end
	end
	return nil, "unrecognized native file format: " .. file
end

return libraryExports

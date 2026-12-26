--- Finds out what a library exports, from the file itself: not every system has a program for this.
const fs = require("fs")

const errors = require("lde-core.base.error")
const View = require("lde-core.native.library-exports.view")

---@alias lde.library.Kind "func" | "data"
---@alias lde.library.Exports table<string, lde.library.Kind>

---@interface lde.library.Format
---@field magic string # What each file of this format starts with.
---@field read fun(view: lde.library.View): lde.library.Exports # Raises if the file is broken.
---@field readObject (fun(view: lde.library.View): lde.library.Exports)? # What an object file has that no other one may have.

---@type lde.library.Format[]
const FORMATS = {
	require("lde-core.native.library-exports.elf"),
	require("lde-core.native.library-exports.pe"),
	require("lde-core.native.library-exports.macho"),
	require("lde-core.native.library-exports.wasm"),
	require("lde-core.native.library-exports.coff").x64,
	require("lde-core.native.library-exports.coff").arm64,
}

const libraryExports = {}

---@param file string
---@param isObject boolean
---@return lde.library.Exports?
---@return string? err
local function readFile(file, isObject)
	const data = fs.read(file)
	if not data then return nil, "could not read " .. file end
	for _, format in ipairs(FORMATS) do
		if data:sub(1, #format.magic) == format.magic then
			const read = isObject and format.readObject or not isObject and format.read
			if not read then return {} end
			const isRead, result = pcall(read, View.new(data))
			if isRead then return result end
			if errors.isKnown(result) then return nil, errors.message(result) end
			error(result, 0)
		end
	end
	return nil, "unrecognized native file format: " .. file
end

---@param file string
---@return lde.library.Exports?
---@return string? err
function libraryExports.exports(file) return readFile(file, false) end

--- What an object file defines, and what may only be there once in a program.
---@param file string
---@return lde.library.Exports?
---@return string? err
function libraryExports.definitions(file) return readFile(file, true) end

return libraryExports

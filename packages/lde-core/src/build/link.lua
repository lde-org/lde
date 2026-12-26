--- A package without anything to build is only a link to its source.
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")
const uniqueSuffix = require("util.system").uniqueSuffix

const link = {}

const sources = {} ---@type table<string, string> # By the place of the link.

local leadsTo ---@type fun(place: string, source: string): boolean

-- The names are our own, as another module may declare the same functions with other types.
if jit.os == "Windows" then
	ffi.cdef([[
		int lde_link_toWide(unsigned int codePage, unsigned long flags, const char *text, int length, unsigned short *wide, int size) __asm__("MultiByteToWideChar");
		void *lde_link_open(const unsigned short *name, unsigned long access, unsigned long share, void *security, unsigned long disposition, unsigned long flags, void *template) __asm__("CreateFileW");
		unsigned long lde_link_finalPath(void *file, unsigned short *path, unsigned long size, unsigned long flags) __asm__("GetFinalPathNameByHandleW");
		int lde_link_close(void *handle) __asm__("CloseHandle");
	]])
	const UTF8, SHARE_ALL, OPEN_EXISTING, BACKUP_SEMANTICS = 65001, 7, 3, 0x02000000
	const SIZE = 32768
	const Buffer = ffi.typeof("uint16_t[?]")
	const name = Buffer(SIZE) --[[@as ffi.ptr<number>]]
	const resolved = Buffer(SIZE) --[[@as ffi.ptr<number>]]

	--- Where a directory really is, as UTF-16. A junction has no text to read, but it can be opened.
	---@param dir string
	---@return string?
	local function finalPath(dir)
		const length = ffi.C.lde_link_toWide(UTF8, 0, dir, #dir, name, SIZE - 1)
		if length <= 0 then return nil end
		name[length] = 0
		const handle = ffi.C.lde_link_open(name, 0, SHARE_ALL, nil, OPEN_EXISTING, BACKUP_SEMANTICS, nil)
		if tonumber(ffi.cast("intptr_t", handle)) == -1 then return nil end
		const size = tonumber(ffi.C.lde_link_finalPath(handle, resolved, SIZE, 0)) or 0
		ffi.C.lde_link_close(handle)
		return size > 0 and size < SIZE and ffi.string(resolved, size * 2) or nil
	end

	leadsTo = function(place, source)
		const found = finalPath(place)
		return found ~= nil and found == finalPath(source)
	end
else
	ffi.cdef([[long lde_link_read(const char *path, char *buffer, size_t size) __asm__("readlink");]])
	const SIZE = 4096
	const buffer = ffi.typeof("char[?]")(SIZE)

	leadsTo = function(place, source)
		const length = tonumber(ffi.C.lde_link_read(place, buffer, SIZE)) or -1
		return length >= 0 and ffi.string(buffer, length) == source
	end
end

--- Windows cannot delete a library which is loaded, but it can rename it. The next build deletes it then.
---@param dir string
function link.clear(dir)
	if not fs.isdir(dir) then
		fs.delete(dir)
		return
	end
	fs.rmdir(dir)
	if not fs.isdir(dir) then return end
	for name in fs.scan(dir, "**") do
		const file = path.join(dir, name)
		if not name:find("%.lde%-old$") then
			const aside = file .. ".lde-old"
			fs.delete(aside)
			fs.move(file, fs.exists(aside) and aside .. "-" .. os.time() or aside)
		end
	end
end

--- Where a link leads to which this process made, or found to be right.
---@param place string
---@return string?
function link.getSource(place) return sources[place] end

--- Makes `place` a link to the source. Another process may load a module through the old link at this moment, so it
--- is replaced by a rename, and left alone if it is right already.
---@param source string
---@param place string
function link.update(source, place)
	sources[place] = source
	const isLink = fs.islink(place)
	if isLink and leadsTo(place, source) then return end
	if not isLink then
		if fs.isdir(place) then link.clear(place) end
		if fs.isdir(place) then
			-- A program still runs with a library in there. It gets the files, and becomes a link the next time.
			fs.copy(source, place)
			return
		end
		-- It may also be a file.
		fs.delete(place)
		fs.mkdirAll(path.dirname(place))
		fs.mklink(source, place)
		return
	end

	const staged = place .. ".lde-link-" .. uniqueSuffix()
	if fs.mklink(source, staged) and fs.move(staged, place) then return end
	-- Windows cannot rename a junction over another one.
	if fs.islink(staged) then fs.delete(staged) end
	fs.delete(place)
	fs.mklink(source, place)
end

return link

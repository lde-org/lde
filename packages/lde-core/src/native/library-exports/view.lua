--- A file as numbers and names. The file may be broken, so everything that is read is checked to be inside of it.
const ffi = require("ffi")

const errors = require("lde-core.base.error")

const Bytes = ffi.typeof("const uint8_t *")

---@class lde.library.View
---@field data string
---@field size integer
---@field private bytes ffi.ptr<ffi.uint8_t> # Into `data`, which has to live as long.
const View = {}
View.__index = View

---@param data string
---@return lde.library.View
function View.new(data)
	return setmetatable({ data = data, size = #data, bytes = ffi.cast(Bytes, data) }, View)
end

--- `count` values which follow each other. Raises if they are not all in the file, so do not read more of them.
---@generic T: ffi.cdata*
---@param ctype ffi.ctype<T>
---@param offset number
---@param count number
---@param name string # For the message.
---@return ffi.ptr<T>
function View:array(ctype, offset, count, name)
	const stop = offset + count * assert(ffi.sizeof(ctype))
	if not (offset >= 0 and count >= 0 and stop <= self.size) then errors.raise(name .. " out of bounds") end
	return ffi.cast(ffi.typeof("const $ *", ctype), self.bytes + offset) --[[@as ffi.ptr<T>]]
end

--- A name which ends with a zero byte before `limit`.
---@param offset number
---@param limit number
---@return string? # nil if it is empty, or has no end.
function View:name(offset, limit)
	if offset < 0 or offset >= limit or limit > self.size then return nil end
	const stop = self.data:find("\0", offset + 1, true)
	if not stop or stop > limit or stop == offset + 1 then return nil end
	return self.data:sub(offset + 1, stop - 1)
end

return View

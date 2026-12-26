const ffi = require("ffi")

const system = {}

-- The names are our own, as another module may declare the same function with other types.
if jit.os == "Windows" then
	ffi.cdef("void lde_sleep(unsigned long milliseconds) __asm__(\"Sleep\");")

	---@param milliseconds number
	function system.sleep(milliseconds) ffi.C.lde_sleep(milliseconds) end
else
	ffi.cdef("int lde_usleep(unsigned int microseconds) __asm__(\"usleep\");")

	---@param milliseconds number
	function system.sleep(milliseconds) ffi.C.lde_usleep(milliseconds * 1000) end
end

--- For names of temporary files, which differ between threads and processes that run at the same time.
---@return string
function system.uniqueSuffix()
	return tostring({}):match("0x(%x+)$") or tostring(os.time())
end

return system

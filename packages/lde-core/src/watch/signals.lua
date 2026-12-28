--- Holds back the signals that would end lde, so that it can stop what it has started first.
const ffi = require("ffi")

if jit.os ~= "Windows" then
	ffi.cdef([[
		int lde_watch_noSignals(void *set) __asm__("sigemptyset");
		int lde_watch_addSignal(void *set, int signal) __asm__("sigaddset");
		int lde_watch_hasSignal(const void *set, int signal) __asm__("sigismember");
		int lde_watch_mask(int how, const void *set, void *old) __asm__("sigprocmask");
		int lde_watch_pending(void *set) __asm__("sigpending");
	]])
end

const HANGUP, INTERRUPT, TERMINATE = 1, 2, 15
const ENDINGS = { HANGUP, INTERRUPT, TERMINATE }
const BLOCK = jit.os == "Linux" and 0 or 1
const SET_SIZE = 128 -- As large as on any system.

const signals = {}

---@return ffi.ptr<ffi.uint8_t>
local function newSet() return ffi.new("uint8_t[?]", SET_SIZE) --[[@as ffi.ptr<ffi.uint8_t>]] end

---@param isHeld boolean # One that has come meanwhile ends lde as soon as this is false.
function signals.hold(isHeld)
	if jit.os == "Windows" then return end
	const set = newSet()
	ffi.C.lde_watch_noSignals(set)
	for _, signal in ipairs(ENDINGS) do ffi.C.lde_watch_addSignal(set, signal) end
	ffi.C.lde_watch_mask(isHeld and BLOCK or BLOCK + 1, set, nil)
end

--- Whether one has come.
---@return boolean
function signals.isPending()
	if jit.os == "Windows" then return false end
	const set = newSet()
	ffi.C.lde_watch_noSignals(set)
	ffi.C.lde_watch_pending(set)
	for _, signal in ipairs(ENDINGS) do
		if ffi.C.lde_watch_hasSignal(set, signal) == 1 then return true end
	end
	return false
end

return signals

--- A filter for system calls, as a small program which the kernel runs for each of them. What is refused looks like a
--- missing permission.
const ffi = require("ffi")

ffi.cdef([[
	struct lde_filter { uint16_t code; uint8_t ifTrue, ifFalse; uint32_t value; };
	struct lde_filter_program { uint16_t length; struct lde_filter *filter; };
]])

const SET_SECCOMP, MODE_FILTER = 22, 2
const LOAD, IS_EQUAL, IS_AT_LEAST, RETURN = 0x20, 0x15, 0x35, 0x06
const ALLOW, REFUSE = 0x7fff0000, 0x00050001 -- EPERM
const NUMBER, ARCHITECTURE, FIRST_ARGUMENT, SECOND_ARGUMENT = 0, 4, 16, 24 -- Where they are in the data of a call.

--- System calls of x86-64 with this bit are those of another, older kind.
const OTHER_KIND = 0x40000000

---@class lde.sandbox.Calls
---@field architecture number
---@field control integer # ioctl
---@field socket integer
---@field others integer[]

const CALLS = { ---@type table<string, lde.sandbox.Calls>
	x64 = {
		architecture = 0xc000003e, control = 16, socket = 41,
		-- ptrace, process_vm_readv, process_vm_writev, kcmp, add_key, request_key, keyctl, bpf, perf_event_open,
		-- userfaultfd, mount, umount2, pivot_root, unshare, setns, open_by_handle_at
		others = { 101, 310, 311, 312, 248, 249, 250, 321, 298, 323, 165, 166, 155, 272, 308, 304 },
	},
	arm64 = {
		architecture = 0xc00000b7, control = 29, socket = 198,
		others = { 117, 270, 271, 272, 217, 218, 219, 280, 241, 282, 40, 39, 41, 97, 268, 265 },
	},
}

--- io_uring does what other calls do, but past this filter: setup, enter, register.
const RINGS = { 425, 426, 427 }

--- To type into the terminal lde runs in: TIOCSTI, TIOCLINUX.
const TYPING = { 0x5412, 0x541C }

--- The internet, in both versions, and what tells programs about the network. The others are local, and lead to services
--- like D-Bus, which start programs outside of the sandbox if they are asked to.
const FAMILIES = { 2, 10, 16 }

const seccomp = {}

function seccomp.install()
	const calls = CALLS[jit.arch]
	if not calls then return end
	const program = {} ---@type { [1]: integer, [2]: integer, [3]: integer, [4]: number }[]
	---@param code integer
	---@param value number
	---@param ifTrue integer?
	---@param ifFalse integer?
	local function add(code, value, ifTrue, ifFalse) program[#program + 1] = { code, ifTrue or 0, ifFalse or 0, value } end
	--- Refuses if what was loaded is this value.
	---@param value number
	local function refuse(value)
		add(IS_EQUAL, value, 0, 1)
		add(RETURN, REFUSE)
	end

	add(LOAD, ARCHITECTURE)
	add(IS_EQUAL, calls.architecture, 1, 0)
	add(RETURN, REFUSE)
	add(LOAD, NUMBER)
	if jit.arch == "x64" then
		add(IS_AT_LEAST, OTHER_KIND, 0, 1)
		add(RETURN, REFUSE)
	end
	for _, number in ipairs(calls.others) do refuse(number) end
	for _, number in ipairs(RINGS) do refuse(number) end
	add(IS_EQUAL, calls.socket, 0, #FAMILIES + 3)
	add(LOAD, FIRST_ARGUMENT)
	for index, family in ipairs(FAMILIES) do add(IS_EQUAL, family, #FAMILIES - index + 1, 0) end
	add(RETURN, REFUSE)
	add(RETURN, ALLOW)
	-- For everything but ioctl it is over here.
	add(IS_EQUAL, calls.control, 1, 0)
	add(RETURN, ALLOW)
	add(LOAD, SECOND_ARGUMENT)
	for _, request in ipairs(TYPING) do refuse(request) end
	add(RETURN, ALLOW)

	const Filter = ffi.typeof("struct lde_filter[?]") --[[@as fun(count: integer): ffi.ptr<lde_filter>]]
	const Program = ffi.typeof("struct lde_filter_program") --[[@as fun(length: integer, filter: ffi.ptr<lde_filter>): ffi.ptr<lde_filter_program>]]
	const filter = Filter(#program)
	const steps = filter --[[@as unknown]] --[[@as table<integer, { [1]: integer }>]]
	for index, step in ipairs(program) do steps[index - 1] = step end
	const compiled = Program(#program, filter)
	const pointer = tonumber(ffi.cast("uintptr_t", ffi.cast("void *", compiled))) or 0
	if ffi.C.lde_landlock_prctl(SET_SECCOMP, MODE_FILTER, pointer, 0, 0) ~= 0 then
		error("cannot filter system calls", 0)
	end
end

return seccomp

--- Landlock says which files a process may use, and is kept by everything it starts. A filter for system calls takes
--- away what Landlock does not cover: the network, other processes, and keys. Neither needs any privilege.
const ffi = require("ffi")

const posix = require("lde-core.sandbox.posix")
const seccomp = require("lde-core.sandbox.seccomp")

ffi.cdef([[
	struct lde_landlock_ruleset { uint64_t files, network, scoped; };
	struct __attribute__((packed)) lde_landlock_path { uint64_t allowed; int32_t directory; };
	long lde_landlock_call(long number, ...) __asm__("syscall");
	int lde_landlock_prctl(int option, unsigned long value, unsigned long a, unsigned long b, unsigned long c) __asm__("prctl");
]])

--- The same on all architectures.
const CREATE_RULESET, ADD_RULE, RESTRICT_SELF = 444, 445, 446
const GET_VERSION, PATH_RULE = 1, 1
const NO_NEW_PRIVILEGES = 38
const PATH_ONLY = 0x200000 + 0x80000 -- O_PATH | O_CLOEXEC

--- Rights are bits. The number of those which the kernel knows depends on its version of Landlock.
const EXECUTE, WRITE_FILE, READ_FILE, READ_DIRECTORY = 1, 2, 4, 8
const TRUNCATE, DEVICE_IOCTL, CONNECT_SOCKET = 2 ^ 14, 2 ^ 15, 2 ^ 16
const FILE_RIGHTS = { 13, 14, 15, 15, 16, 16, 16, 16, 17 } -- How many bits, by version.
const READ = EXECUTE + READ_FILE + READ_DIRECTORY
const READ_ONE_FILE = EXECUTE + READ_FILE

const Ruleset = ffi.typeof("struct lde_landlock_ruleset") --[[@as fun(files: number, network: number, scoped: number): ffi.ptr<lde_landlock_ruleset>]]
const PathRule = ffi.typeof("struct lde_landlock_path") --[[@as fun(allowed: number, directory: number): ffi.ptr<lde_landlock_path>]]

---@param number integer
---@param ... unknown
---@return integer
local function call(number, ...)
	const args = { ... }
	for index, arg in ipairs(args) do args[index] = type(arg) == "number" and ffi.cast("long", arg) or arg end
	return tonumber(ffi.C.lde_landlock_call(number, unpack(args))) or -1
end

---@return integer # 0 without Landlock.
local function getVersion()
	-- For an app of Android, a system call which it does not know is the end of the process.
	if os.getenv("ANDROID_ROOT") then return 0 end
	return math.max(call(CREATE_RULESET, 0, 0, GET_VERSION), 0)
end

---@param value number
---@param bit number
---@return boolean
local function has(value, bit) return math.floor(value / bit) % 2 == 1 end

const linux = { isOffline = true }

function linux.isSupported() return getVersion() > 0 end

---@param ruleset integer
---@param paths string[]
---@param onDirectory number
---@param onFile number
local function allow(ruleset, paths, onDirectory, onFile)
	const fs = require("fs")
	for _, path in ipairs(paths) do
		const descriptor = ffi.C.lde_sandbox_open(path, PATH_ONLY)
		if descriptor >= 0 then
			const rule = PathRule(fs.isdir(path) and onDirectory or onFile, descriptor)
			if call(ADD_RULE, ruleset, PATH_RULE, rule, 0) ~= 0 then error("cannot allow " .. path .. " in the sandbox", 0) end
			ffi.C.lde_sandbox_close(descriptor)
		end
	end
end

function linux.limit() posix.limitWorker() end

---@param policy lde.sandbox.Policy
function linux.restrict(policy)
	const version = getVersion()
	local rights = 2 ^ (FILE_RIGHTS[version] or FILE_RIGHTS[#FILE_RIGHTS] or 13) - 1
	-- To look up a name in the network may take a socket which is a file.
	if policy.hasNetwork and has(rights, CONNECT_SOCKET) then rights -= CONNECT_SOCKET end
	const hasScopes = version >= 6
	-- TCP can neither be offered nor used, sockets without a file neither, and processes outside get no signals.
	const rules = Ruleset(rights, not policy.hasNetwork and version >= 4 and 3 or 0,
		hasScopes and (policy.hasNetwork and 2 or 3) or 0)
	const size = hasScopes and 24 or version >= 4 and 16 or 8
	const ruleset = call(CREATE_RULESET, rules, size, 0)
	if ruleset < 0 then error("cannot make a sandbox", 0) end

	const everywhere = has(rights, CONNECT_SOCKET) and rights - CONNECT_SOCKET or rights
	const ofFile = READ_ONE_FILE + WRITE_FILE + (has(rights, TRUNCATE) and TRUNCATE or 0)
		+ (has(rights, DEVICE_IOCTL) and DEVICE_IOCTL or 0)
	allow(ruleset, policy.write, everywhere, ofFile)
	allow(ruleset, policy.read, READ, READ_ONE_FILE)

	-- A program with more rights than its user, like sudo, does not get them any more.
	if ffi.C.lde_landlock_prctl(NO_NEW_PRIVILEGES, 1, 0, 0, 0) ~= 0 or call(RESTRICT_SELF, ruleset, 0) ~= 0 then
		error("cannot enter the sandbox", 0)
	end
	ffi.C.lde_sandbox_close(ruleset)
	seccomp.install(policy.hasNetwork)
end

---@param policy lde.sandbox.Policy
---@param program string
---@param args string[]
---@param variables string[]
---@return never
function linux.run(policy, program, args, variables)
	posix.limitTools()
	linux.restrict(policy)
	posix.become(program, args, variables)
end

return linux

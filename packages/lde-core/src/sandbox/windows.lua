--- Windows asks twice whether a program with a restricted token may use something: once for the user, and once for the
--- few groups in the token. What belongs to the user is not open to these. One of them is made up for each build, and
--- its directories let it in.
const ffi = require("ffi")

const access = require("lde-core.sandbox.windows-access")
const commandLine = require("lde-core.sandbox.windows-command-line")

ffi.cdef([[
	struct lde_sandbox_group { void *sid; unsigned long attributes; };
	struct lde_sandbox_groups { unsigned long count; struct lde_sandbox_group groups[1]; };
	struct lde_sandbox_startup { unsigned long size; char *reserved, *desktop, *title; unsigned long numbers[7], flags; unsigned short show, more; void *unused, *input, *output, *errors; };
	struct lde_sandbox_process { void *process, *thread; unsigned long id, threadId; };
	struct lde_sandbox_limits {
		long long processTime, jobTime; unsigned long flags; size_t least, most; unsigned long processes; size_t affinity;
		unsigned long priority, scheduling; unsigned long long transfers[6]; size_t processMemory, jobMemory, peaks[2];
	};
	void *lde_sandbox_self(void) __asm__("GetCurrentProcess");
	void *lde_sandbox_standard(unsigned long which) __asm__("GetStdHandle");
	int lde_sandbox_inherit(void *handle, unsigned long mask, unsigned long flags) __asm__("SetHandleInformation");
	void *lde_sandbox_job(void *security, const char *name) __asm__("CreateJobObjectA");
	int lde_sandbox_setJob(void *job, int kind, void *value, unsigned long size) __asm__("SetInformationJobObject");
	int lde_sandbox_joinJob(void *job, void *process) __asm__("AssignProcessToJobObject");
	void *lde_sandbox_mutex(void *security, int isOwned, const char *name) __asm__("CreateMutexA");
	int lde_sandbox_release(void *mutex) __asm__("ReleaseMutex");
	int lde_sandbox_close(void *handle) __asm__("CloseHandle");
	unsigned long lde_sandbox_resume(void *thread) __asm__("ResumeThread");
	unsigned long lde_sandbox_wait(void *handle, unsigned long milliseconds) __asm__("WaitForSingleObject");
	int lde_sandbox_exitCode(void *process, unsigned long *code) __asm__("GetExitCodeProcess");
	int lde_sandbox_terminate(void *process, unsigned int code) __asm__("TerminateProcess");
	unsigned long lde_sandbox_lastError(void) __asm__("GetLastError");
	int lde_sandbox_token(void *process, unsigned long rights, void **token) __asm__("OpenProcessToken");
	int lde_sandbox_tokenInfo(void *token, int kind, void *value, unsigned long size, unsigned long *needed) __asm__("GetTokenInformation");
	int lde_sandbox_setToken(void *token, int kind, void *value, unsigned long size) __asm__("SetTokenInformation");
	int lde_sandbox_restrict(void *token, unsigned long flags, unsigned long disabled, struct lde_sandbox_group *disable, unsigned long removed, void *remove, unsigned long restricting, struct lde_sandbox_group *restrict, void **restricted) __asm__("CreateRestrictedToken");
	int lde_sandbox_start(void *token, const char *program, char *command, void *a, void *b, int inherits, unsigned long flags, const char *environment, const char *directory, struct lde_sandbox_startup *startup, struct lde_sandbox_process *process) __asm__("CreateProcessAsUserA");
]])

const security = ffi.load("advapi32")

const TOKEN_RIGHTS = 0x1 + 0x2 + 0x8 + 0x80 -- To start with it, copy it, ask it, and to change its defaults.
const TOKEN_USER, TOKEN_GROUPS, TOKEN_DEFAULTS = 1, 2, 6
const NO_PRIVILEGES = 1
const IS_LOGON = 0xC0000000
const JOB_USER_INTERFACE, JOB_LIMITS = 4, 9
const LIMIT_TIME, LIMIT_PRIORITY, LIMIT_MEMORY, LEAVES_CHILDREN_OUT, ENDS_WITH_US = 0x2, 0x20, 0x100, 0x1000, 0x2000
const BELOW_NORMAL = 0x4000
const SUSPENDED, NO_WINDOW = 0x4, 0x08000000
const USES_HANDLES = 0x100
const FOREVER = 0xFFFFFFFF
const GIGABYTE = 1024 * 1024 * 1024
const SECOND = 10000000 -- In steps of 100 ns.

const Pointer = ffi.typeof("void *[1]") --[[@as fun(): ffi.ptr<ffi.ptr<unknown>>]]
const Bytes = ffi.typeof("uint8_t[?]") --[[@as fun(size: integer): ffi.ptr<ffi.uint8_t>]]
const Number = ffi.typeof("unsigned long[1]") --[[@as fun(): ffi.ptr<number>]]
const Groups = ffi.typeof("struct lde_sandbox_group[?]") --[[@as fun(count: integer): ffi.ptr<lde_sandbox_group>]]
const Limits = ffi.typeof("struct lde_sandbox_limits") --[[@as fun(): lde_sandbox_limits]]
const Startup = ffi.typeof("struct lde_sandbox_startup") --[[@as fun(): lde_sandbox_startup]]
const Process = ffi.typeof("struct lde_sandbox_process") --[[@as fun(): lde_sandbox_process]]

const windows = {}

function windows.isSupported() return true end

---@param what string
---@return never
local function fail(what)
	error(("cannot enter the sandbox: %s failed with error %d"):format(what, tonumber(ffi.C.lde_sandbox_lastError()) or 0), 0)
end

---@param token ffi.ptr<unknown>
---@param kind integer
---@return ffi.ptr<ffi.uint8_t>
local function readToken(token, kind)
	const needed = Number()
	security.lde_sandbox_tokenInfo(token, kind, nil, 0, needed)
	const value = Bytes(tonumber(needed[0]) or 0)
	if security.lde_sandbox_tokenInfo(token, kind, value, needed[0], needed) == 0 then fail("GetTokenInformation") end
	return value
end

--- A token which only opens what is open to everybody on this machine, or to one of the groups.
---@param groups ffi.ptr<unknown>[]
---@param names string[] # The same, as text.
---@return ffi.ptr<unknown>
local function makeToken(groups, names)
	const own = Pointer()
	if security.lde_sandbox_token(ffi.C.lde_sandbox_self(), TOKEN_RIGHTS, own) == 0 then fail("OpenProcessToken") end
	const token = own[0] --[[@as ffi.ptr<unknown>]]

	const all = { access.toSid("S-1-1-0"), access.toSid("S-1-5-32-545") } -- Everyone, and Users.
	for _, group in ipairs(groups) do all[#all + 1] = group end
	-- Without that of the session, a program gets no console and does not start.
	const held = readToken(token, TOKEN_GROUPS)
	const list = ffi.cast("struct lde_sandbox_groups *", held)
	for index = 0, (tonumber(list.count) or 0) - 1 do
		const group = list.groups[index]
		if (tonumber(group.attributes) or 0) >= IS_LOGON then all[#all + 1] = group.sid end
	end

	const restricting, disabled = Groups(#all), Groups(1)
	for index, group in ipairs(all) do restricting[index - 1].sid = group end
	disabled[0].sid = access.toSid("S-1-5-32-544") -- Administrators.
	const restricted = Pointer()
	if security.lde_sandbox_restrict(token, NO_PRIVILEGES, 1, disabled, 0, nil, #all, restricting, restricted) == 0 then
		fail("CreateRestrictedToken")
	end

	-- What it makes without a parent directory, like a pipe, has to be open to itself.
	const user = readToken(token, TOKEN_USER)
	const defaults = access.toDefaults(ffi.cast("struct lde_sandbox_group *", user).sid, names)
	if security.lde_sandbox_setToken(restricted[0], TOKEN_DEFAULTS, defaults, ffi.sizeof("void *")) == 0 then
		fail("SetTokenInformation")
	end
	return restricted[0] --[[@as ffi.ptr<unknown>]]
end

---@param seconds number
---@param flags integer
---@return ffi.ptr<unknown>
local function makeJob(seconds, flags)
	const job, limits = ffi.C.lde_sandbox_job(nil, nil), Limits()
	limits.flags = LIMIT_TIME + LIMIT_PRIORITY + LIMIT_MEMORY + flags
	limits.processTime = seconds * SECOND
	limits.priority = BELOW_NORMAL
	limits.processMemory = 8 * GIGABYTE
	if ffi.C.lde_sandbox_setJob(job, JOB_LIMITS, limits, ffi.sizeof(limits)) == 0 then fail("SetInformationJobObject") end
	return job
end

--- For the build script itself. What it starts has limits of its own.
function windows.limit() ffi.C.lde_sandbox_joinJob(makeJob(60, LEAVES_CHILDREN_OUT), ffi.C.lde_sandbox_self()) end

--- Only one process at a time changes rights: each reads a list, adds itself, and writes it to all that is below. And a
--- directory which looks open has to be so with all that is in there.
---@param change fun()
local function alone(change)
	const mutex = ffi.C.lde_sandbox_mutex(nil, 0, "Local\\lde-sandbox-access")
	ffi.C.lde_sandbox_wait(mutex, FOREVER)
	const isDone, err = pcall(change)
	ffi.C.lde_sandbox_release(mutex)
	ffi.C.lde_sandbox_close(mutex)
	if not isDone then error(err, 0) end
end

--- The group of a build, and that of those which may read all in the project.
---@param policy lde.sandbox.Policy
---@return string own
---@return string? project
local function getGroups(policy)
	return access.nameFor(policy.write[1] or ""), policy.project and access.nameFor("project\n" .. policy.project)
end

---@param policy lde.sandbox.Policy
local function openWritable(policy)
	const own, project = getGroups(policy)
	for _, place in ipairs(policy.write) do
		access.allow(place, access.toSid(own), true)
		if project then access.allow(place, access.toSid(project), false) end
	end
end

---@param policy lde.sandbox.Policy
function windows.prepare(policy) alone(|| -> openWritable(policy)) end

---@param policy lde.sandbox.Policy
---@param program string
---@param args string[]
---@param variables string[]
---@return never
function windows.run(policy, program, args, variables)
	const own, project = getGroups(policy)
	const shared = access.nameFor("tools")
	const ownSid, sharedSid = access.toSid(own), access.toSid(shared)
	const groups = { ownSid, sharedSid } ---@type ffi.ptr<unknown>[]
	if project and policy.readsProject then groups[#groups + 1] = access.toSid(project) end
	alone(function()
		openWritable(policy)
		for _, place in ipairs(policy.write) do access.allowWay(place, sharedSid) end
		for _, place in ipairs(policy.shared or {}) do
			access.allow(place, sharedSid, false)
			access.allowNames(place, sharedSid)
		end
		for _, place in ipairs(policy.read) do access.allow(place, ownSid, false, unpack(groups, 2)) end
		access.allowWindows(sharedSid)
	end)

	const job = makeJob(60 * 60, ENDS_WITH_US)
	const interface = Number()
	interface[0] = 0xFF -- No windows of others, no clipboard, no settings.
	ffi.C.lde_sandbox_setJob(job, JOB_USER_INTERFACE, interface, ffi.sizeof(interface))

	const startup, process = Startup(), Process()
	startup.size = ffi.sizeof(startup)
	startup.flags = USES_HANDLES
	-- Input is missing: a tool that reads it finds nothing.
	startup.output, startup.errors = ffi.C.lde_sandbox_standard(-11), ffi.C.lde_sandbox_standard(-12)
	ffi.C.lde_sandbox_inherit(startup.output, 1, 1)
	ffi.C.lde_sandbox_inherit(startup.errors, 1, 1)
	const line = commandLine(program, args)
	const command = ffi.typeof("char[?]")(#line + 1)
	ffi.copy(command, line)
	const environment = table.concat(variables, "\0") .. "\0\0"
	if security.lde_sandbox_start(makeToken(groups, { own, shared }), nil, command, nil, nil, 1, SUSPENDED + NO_WINDOW,
		environment, nil, startup, process) == 0 then
		io.stderr:write(program, ": cannot be started, error ", tostring(tonumber(ffi.C.lde_sandbox_lastError())), "\n")
		os.exit(127)
	end
	if ffi.C.lde_sandbox_joinJob(job, process.process) == 0 then
		ffi.C.lde_sandbox_terminate(process.process, 1)
		fail("AssignProcessToJobObject")
	end
	ffi.C.lde_sandbox_resume(process.thread)
	ffi.C.lde_sandbox_wait(process.process, FOREVER)
	const code = Number()
	ffi.C.lde_sandbox_exitCode(process.process, code)
	os.exit(tonumber(code[0]) == 0 and 0 or math.min(tonumber(code[0]) or 1, 255))
end

return windows

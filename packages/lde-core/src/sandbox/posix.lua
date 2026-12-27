--- What Linux and macOS have in common: limits, and to become another program.
const ffi = require("ffi")

ffi.cdef([[
	struct lde_sandbox_rlimit { unsigned long long current, maximum; };
	int lde_sandbox_execve(const char *path, const char *const *argv, const char *const *envp) __asm__("execve");
	int lde_sandbox_access(const char *path, int mode) __asm__("access");
	int lde_sandbox_setrlimit(int resource, const struct lde_sandbox_rlimit *limit) __asm__("setrlimit");
	int lde_sandbox_getrlimit(int resource, struct lde_sandbox_rlimit *limit) __asm__("getrlimit");
	int lde_sandbox_nice(int increment) __asm__("nice");
	int lde_sandbox_open(const char *path, int flags, ...) __asm__("open");
	int lde_sandbox_dup2(int from, int to) __asm__("dup2");
	int lde_sandbox_close(int descriptor) __asm__("close");
	char *lde_sandbox_strerror(int code) __asm__("strerror");
]])

const Limit = ffi.typeof("struct lde_sandbox_rlimit") --[[@as fun(current: number, maximum: number): ffi.ptr<lde_sandbox_rlimit>]]
const Strings = ffi.typeof("const char *[?]") --[[@as fun(count: integer): table<integer, string?>]]

const CPU_TIME, FILE_SIZE, DATA, CORE = 0, 1, 2, 4
const GIGABYTE = 1024 * 1024 * 1024
const EXECUTABLE = 1

const posix = {}

--- Builds go on in the background, and leave the processor to others who need it.
const NICENESS = 10

---@param resource integer
---@param value number
---@param maximum number? # What the programs it starts may raise it to.
local function limit(resource, value, maximum) ffi.C.lde_sandbox_setrlimit(resource, Limit(value, maximum or value)) end

--- For the build script itself. Its own checks do not see a single slow function, like a search with a bad pattern.
function posix.limitWorker()
	ffi.C.lde_sandbox_nice(NICENESS)
	limit(CPU_TIME, 60, 60 * 60)
end

--- For compilers and tools. They need a lot, but not without an end.
function posix.limitTools()
	limit(CPU_TIME, 60 * 60)
	limit(FILE_SIZE, 4 * GIGABYTE)
	limit(CORE, 0)
	-- macOS counts what is mapped as well, which is a lot more than what is used.
	if jit.os == "Linux" then limit(DATA, 8 * GIGABYTE) end
end

---@param program string
---@param variables string[]
---@return string?
local function find(program, variables)
	if program:find("/", 1, true) then return program end
	for _, variable in ipairs(variables) do
		for dir in (variable:match("^PATH=(.*)$") or ""):gmatch("[^:]+") do
			const file = dir .. "/" .. program
			-- A directory passes for something to execute.
			if ffi.C.lde_sandbox_access(file, EXECUTABLE) == 0 and not require("fs").isdir(file) then return file end
		end
	end
	return nil
end

--- Becomes the program. Only standard output and errors stay open: what else is open could be used from inside.
---@param program string
---@param args string[]
---@param variables string[]
---@return never
function posix.become(program, args, variables)
	const input = ffi.C.lde_sandbox_open("/dev/null", 0)
	ffi.C.lde_sandbox_dup2(input, 0)
	for descriptor = 3, 1024 do ffi.C.lde_sandbox_close(descriptor) end

	const file = find(program, variables)
	if not file then
		io.stderr:write(program, ": not found\n")
		os.exit(127)
	end
	const argv, envp = Strings(#args + 2), Strings(#variables + 1)
	argv[0] = program
	for index, arg in ipairs(args) do argv[index] = arg end
	for index, variable in ipairs(variables) do envp[index - 1] = variable end
	ffi.C.lde_sandbox_execve(file, argv --[[@as unknown]] --[[@as ffi.ptr<ffi.ptr<ffi.char>>]], envp --[[@as unknown]] --[[@as ffi.ptr<ffi.ptr<ffi.char>>]])
	io.stderr:write(file, ": ", ffi.string(ffi.C.lde_sandbox_strerror(ffi.errno())), "\n")
	os.exit(126)
end

return posix

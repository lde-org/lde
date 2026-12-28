--- On Windows, a job has everything that a process starts. The system ends all of it when lde is gone, whatever ended that.
const ffi = require("ffi")

ffi.cdef([[
	struct lde_watch_limits {
		long long times[2]; unsigned long flags; size_t sizes[2]; unsigned long processes; size_t affinity;
		unsigned long classes[2]; unsigned long long transfers[6]; size_t memory[4];
	};
	void *lde_watch_job(void *security, const char *name) __asm__("CreateJobObjectA");
	int lde_watch_setJob(void *job, int kind, void *value, unsigned long size) __asm__("SetInformationJobObject");
	int lde_watch_joinJob(void *job, void *process) __asm__("AssignProcessToJobObject");
	int lde_watch_endJob(void *job, unsigned int code) __asm__("TerminateJobObject");
	void *lde_watch_open(unsigned long rights, int inherits, unsigned long id) __asm__("OpenProcess");
	int lde_watch_close(void *handle) __asm__("CloseHandle");
]])

const LIMITS, ENDS_WITH_US = 9, 0x2000
const TERMINATE, SET_QUOTA = 0x1, 0x100

const Limits = ffi.typeof("struct lde_watch_limits") --[[@as fun(): lde_watch_limits]]

---@class lde.watch.Job: lde.watch.Tree
---@field private job ffi.ptr<unknown>
---@field private child process.Child
local Job = {}
Job.__index = Job

---@param child process.Child
---@return lde.watch.Job
function Job.of(child)
	const job = ffi.C.lde_watch_job(nil, nil)
	const limits = Limits()
	limits.flags = ENDS_WITH_US
	ffi.C.lde_watch_setJob(job, LIMITS, limits, ffi.sizeof(limits))
	const handle = ffi.C.lde_watch_open(TERMINATE + SET_QUOTA, 0, child.pid)
	ffi.C.lde_watch_joinJob(job, handle)
	ffi.C.lde_watch_close(handle)
	return setmetatable({ job = job, child = child }, Job)
end

--- Windows has no way to ask a program to end, so it is always by force.
---@param isForced boolean
function Job:stop(isForced)
	if not isForced then
		ffi.C.lde_watch_endJob(self.job, 1)
		return
	end
	ffi.C.lde_watch_close(self.job)
	if not self.child:poll() then self.child:kill() end
end

return Job

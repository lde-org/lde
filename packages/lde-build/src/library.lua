--- Makes a shared library of C code. Each source is compiled once, to an object file, and the library is linked from
--- these. They are kept in `.lde-static` beside it, with a list of them: `lde compile` links the objects into the
--- program it makes, instead of the library.
const fs = require("fs")
const path = require("path")
const process = require("process")

const launch = require("lde-build.launch")
const system = require("util.system")

--- Compilers at the same time, for one library. Each needs memory, too.
const MAX_RUNNING = math.min(system.getProcessorCount(), 16)

const POLL_MILLISECONDS = 1

const library = {}

---@class lde.build.LibraryOptions
---@field output string # Absolute.
---@field compiled string[]? # The names of the object files, for others than those lde would choose.
---@field compiler string
---@field linker string? # If it is not the compiler.
---@field process process.Options
---@field wrap lde.build.wrap? # Locks in the compiler.
---@field variables table<string, string>? # For it, if it is not locked in.
---@field compile string[] # Flags to compile a source with.
---@field getExtraFlags (fun(source: string, object: string): string[])? # And for one of them. With a store: a depfile.
---@field sources string[]
---@field getLinkArguments (fun(objects: string[], output: string): string[])? # nil if only the objects are wanted.
---@field objects string[]? # Made by somebody else, absolute.
---@field store lde.build.ObjectStore? # Has objects of earlier builds.
---@field libraries string[] # What a program needs that contains the objects: archives, and flags of the linker.

---@class lde.build.Step
---@field place integer # Of its source. 0 is the link.
---@field compilation lde.build.Compilation? # If its object may be kept.
---@field startedAt integer
---@field child process.Child

--- Something which is being made. Call `poll` until it returns true, or `finish` to wait.
---@interface lde.build.Pending
---@field stderr string # Why it failed.
---@field poll fun(self: Self): boolean
---@field finish fun(self: Self): boolean

---@class lde.build.Job
---@field options lde.build.LibraryOptions
---@field stdout string
---@field stderr string
---@field private messages { stdout: string, stderr: string }[] # By place: whoever ends first is chance.
---@field private compiled string[]
---@field private running lde.build.Step[]
---@field private next integer # The source to compile next, or one more than there are to link.
---@field private hasFailed boolean
const Job = {}
Job.__index = Job

---@param output string
---@param ... string
---@return string
local function besideOutput(output, ...)
	return path.join(path.dirname(output), ".lde-static", ...)
end

--- The list of the objects which a library consists of.
---@param output string
---@return string
function library.getList(output) return besideOutput(output, path.basename(output) .. ".meta") end

--- A directory for what belongs to one library only.
---@param output string
---@param kind "obj" | "lib" | "alone"
---@return string
function library.getOwnDir(output, kind)
	const dir = besideOutput(output, kind, (path.basename(output):gsub("[^%w]", "_")))
	fs.mkdirAll(dir)
	return dir
end

--- Copies files to where the next build step cannot delete them. Two may have the same name, so they are numbered.
---@param files string[]
---@param output string
---@param kind "obj" | "lib"
---@return string[]
function library.keep(files, output, kind)
	const kept = {} ---@type string[]
	if #files == 0 then return kept end
	const dir = library.getOwnDir(output, kind)
	for index, file in ipairs(files) do
		const copy = path.join(dir, "given-" .. index .. "-" .. path.basename(file))
		if not fs.copy(file, copy) then error("failed to copy " .. file, 0) end
		kept[index] = copy
	end
	return kept
end

---@private
---@param program string
---@param args string[]
---@param place integer
---@param compilation lde.build.Compilation?
function Job:run(program, args, place, compilation)
	const child, err = process.spawn(launch.prepare(self.options, program, args, self.options.process))
	if child then
		self.running[#self.running + 1] = { place = place, child = child, compilation = compilation, startedAt = os.time() }
	else
		self.hasFailed, self.stderr = true, err or ""
	end
end

--- The compiler runs in another directory than this process.
---@private
---@param file string
---@return string
function Job:absolute(file)
	const cwd = self.options.process.cwd
	return (path.isAbsolute(file) or not cwd) and file or path.join(cwd, file)
end

--- Takes the object which was made of the same before, or compiles it.
---@private
---@param place integer
function Job:compile(place)
	const options, store, cwd = self.options, self.options.store, self.options.process.cwd
	const source, object = assert(options.sources[place]), assert(self.compiled[place])
	const compilation = store and cwd and store:begin(options.compile, source, cwd, args -> launch.exec(options, options.compiler, args, options.process)) or nil
	const extra = options.getExtraFlags and options.getExtraFlags(source, object) or {}
	const known = store and compilation and store:get(compilation, self:absolute(object))
	if known then
		self.messages[place] = { stdout = "", stderr = known.messages }
		fs.write(self:absolute(object .. ".d"), known.rule)
		return
	end
	const args = {} ---@type string[]
	for index, flag in ipairs(options.compile) do args[index] = flag end
	for _, list in ipairs({ extra, { "-c", source, "-o", object } }) do
		for _, arg in ipairs(list) do args[#args + 1] = arg end
	end
	self:run(options.compiler, args, place, compilation)
end

---@private
function Job:startNext()
	const options = self.options
	while not self.hasFailed and self.next <= #options.sources and #self.running < MAX_RUNNING do
		self:compile(self.next)
		self.next += 1
	end
	if self.hasFailed or #self.running > 0 or self.next ~= #options.sources + 1 then return end
	self.next += 1
	if not options.getLinkArguments then return end
	self:run(options.linker or options.compiler, options.getLinkArguments(self.compiled, options.output), 0)
end

---@private
---@param step lde.build.Step
function Job:take(step)
	const code, stdout, stderr = step.child:wait()
	if step.compilation and code == 0 then
		const object = self:absolute(assert(self.compiled[step.place]))
		const rule = fs.read(object .. ".d")
		if rule then assert(self.options.store):put(step.compilation, object, rule, (stdout or "") .. (stderr or ""), step.startedAt) end
	end
	const place = step.place == 0 and #self.options.sources + 1 or step.place
	const isSilent = code ~= 0 and (stderr or "") == "" and (stdout or "") == ""
	self.messages[place] = { stdout = stdout or "", stderr = isSilent and "exited with code " .. tostring(code) or stderr or "" }
	self.hasFailed = self.hasFailed or code ~= 0
end

---@private
function Job:joinMessages()
	for place = 1, #self.options.sources + 1 do
		const said = self.messages[place]
		if said then
			self.stdout ..= said.stdout
			self.stderr ..= said.stderr
		end
	end
	self.messages = {}
end

--- Goes on without waiting.
---@return boolean hasEnded
function Job:poll()
	for index = #self.running, 1, -1 do
		const step = assert(self.running[index])
		if step.child:poll() ~= nil then
			table.remove(self.running, index)
			self:take(step)
		end
	end
	self:startNext()
	return #self.running == 0
end

---@private
function Job:writeList()
	const options = self.options
	const artifact = path.basename(options.output)
	const lines = { "v1", "artifact " .. artifact }
	for _, object in ipairs(self.compiled) do lines[#lines + 1] = "object " .. object end
	for _, object in ipairs(options.objects or {}) do lines[#lines + 1] = "object " .. object end
	for _, name in ipairs(options.libraries) do lines[#lines + 1] = "lib " .. name end
	fs.mkdirAll(besideOutput(options.output))
	assert(fs.write(library.getList(options.output), table.concat(lines, "\n") .. "\n"),
		"failed to write the list of objects of " .. artifact)
end

--- Waits until it is done.
---@return boolean isDone # What the compiler said is in `stdout` and `stderr`.
function Job:finish()
	while not self:poll() do system.sleep(POLL_MILLISECONDS) end
	self:joinMessages()
	if not self.hasFailed and self.options.getLinkArguments then self:writeList() end
	return not self.hasFailed
end

---@param options lde.build.LibraryOptions
---@return lde.build.Job
function library.start(options)
	const compiled = options.compiled or {} ---@type string[]
	if #options.sources > 0 and not options.compiled then
		const dir = library.getOwnDir(options.output, "obj")
		for index, source in ipairs(options.sources) do
			compiled[index] = path.join(dir, index .. "-" .. path.basename(source):gsub("%.%w+$", "") .. ".o")
		end
	end
	if options.store then options.store:forgetFiles() end
	const job = setmetatable({
		options = options, stdout = "", stderr = "", messages = {}, compiled = compiled, running = {}, next = 1, hasFailed = false,
	}, Job)
	job:startNext()
	return job
end

return library

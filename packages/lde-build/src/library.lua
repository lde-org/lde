--- Makes a shared library of C code. Each source is compiled once, to an object file, and the library is linked from
--- these. They are kept in `.lde-static` beside it, with a list of them: `lde compile` links the objects into the
--- program it makes, instead of the library.
const fs = require("fs")
const path = require("path")
const process = require("process")

const launch = require("lde-build.launch")

--- Compilers at the same time, for one library.
const MAX_RUNNING = 4

const library = {}

---@class lde.build.LibraryOptions
---@field output string # Absolute.
---@field compiler string
---@field linker string? # If it is not the compiler.
---@field process process.Options
---@field wrap lde.build.wrap? # Locks in the compiler.
---@field variables table<string, string>? # For it, if it is not locked in.
---@field compile string[] # Flags to compile a source with.
---@field getExtraFlags (fun(source: string, object: string): string[])? # And for one of them.
---@field sources string[]
---@field getLinkArguments fun(objects: string[], output: string): string[]
---@field objects string[]? # Made by somebody else, absolute.
---@field libraries string[] # What a program needs that contains the objects: archives, and flags of the linker.

---@class lde.build.Step
---@field place integer # Of its source. 0 is the link.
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
function Job:run(program, args, place)
	const child, err = process.spawn(launch.prepare(self.options, program, args, self.options.process))
	if child then
		self.running[#self.running + 1] = { place = place, child = child }
	else
		self.hasFailed, self.stderr = true, err or ""
	end
end

---@private
function Job:startNext()
	const options = self.options
	while not self.hasFailed and self.next <= #options.sources and #self.running < MAX_RUNNING do
		const args = {} ---@type string[]
		for index, flag in ipairs(options.compile) do args[index] = flag end
		const source, object = assert(options.sources[self.next]), assert(self.compiled[self.next])
		for _, flag in ipairs(options.getExtraFlags and options.getExtraFlags(source, object) or {}) do args[#args + 1] = flag end
		for _, arg in ipairs({ "-c", source, "-o", object }) do args[#args + 1] = arg end
		self:run(options.compiler, args, self.next)
		self.next += 1
	end
	if self.hasFailed or #self.running > 0 or self.next ~= #options.sources + 1 then return end
	self.next += 1
	self:run(options.linker or options.compiler, options.getLinkArguments(self.compiled, options.output), 0)
end

---@private
---@param step lde.build.Step
function Job:take(step)
	const code, stdout, stderr = step.child:wait()
	self.stdout ..= stdout or ""
	self.stderr ..= stderr or ""
	if code ~= 0 then
		self.hasFailed = true
		if self.stderr == "" then self.stderr = "exited with code " .. tostring(code) end
	end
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
	while #self.running > 0 do
		self:take(assert(table.remove(self.running, 1)))
		self:startNext()
	end
	if not self.hasFailed then self:writeList() end
	return not self.hasFailed
end

---@param options lde.build.LibraryOptions
---@return lde.build.Job
function library.start(options)
	const compiled = {} ---@type string[]
	if #options.sources > 0 then
		const dir = library.getOwnDir(options.output, "obj")
		for index, source in ipairs(options.sources) do
			compiled[index] = path.join(dir, index .. "-" .. path.basename(source):gsub("%.%w+$", "") .. ".o")
		end
	end
	const job = setmetatable({
		options = options, stdout = "", stderr = "", compiled = compiled, running = {}, next = 1, hasFailed = false,
	}, Job)
	job:startNext()
	return job
end

return library

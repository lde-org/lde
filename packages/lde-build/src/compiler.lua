--- `build:cc`: runs the C compiler with whatever the build script gives it.
const path = require("path")

const arguments = require("lde-build.arguments")
const launch = require("lde-build.launch")
const library = require("lde-build.library")

const compiler = {}

--- Modules which are loaded by a running lde reach its LuaJIT through this, so that there is only one.
const STUB = "liblde_stub.a"

--- On Windows, the compiler needs the libraries beside it.
---@param program string
---@return table<string, string>?
local function getVariables(program)
	if jit.os ~= "Windows" or not program:find("[/\\]") then return nil end
	const dir, searchPath = path.dirname(program), os.getenv("PATH") or ""
	return not searchPath:find(dir, 1, true) and { PATH = dir .. ";" .. searchPath } or nil
end

--- What the build script wrote, and what it does not have to know: the target, and where Lua is.
---@param options lde.build.Options
---@param args string[]
---@param isWeb boolean
---@return string[]
local function complete(options, args, isWeb)
	const all = {} ---@type string[]
	-- The compiler for the web has the headers already.
	if not isWeb and arguments.hasCSource(args) then
		all[1], all[2] = "-idirafter", path.join(options.getLuajitDir(), "include")
	end
	all[#all + 1] = options.targetFlag
	for _, arg in ipairs(args) do all[#all + 1] = arg end
	return all
end

---@param args string[]
---@param text string
---@return boolean
local function hasArgument(args, text)
	for _, arg in ipairs(args) do
		if arg:find(text, 1, true) then return true end
	end
	return false
end

--- The archives which a program has to be linked with. Those in the output directory are copied, as the build script
--- may delete them.
---@param options lde.build.Options
---@param sorted lde.build.Arguments
---@param output string
---@return string[]
local function getArchives(options, sorted, output)
	const inside, outside = {}, {} ---@type string[], string[]
	const root = path.normalize(options.outDir) .. path.separator
	for _, archive in ipairs(sorted.archives) do
		const file = path.normalize(path.isAbsolute(archive) and archive or path.join(options.outDir, archive))
		if path.basename(file) ~= STUB then
			const list = file:sub(1, #root) == root and inside or outside
			list[#list + 1] = file
		end
	end
	const archives = library.keep(inside, output, "lib")
	for _, archive in ipairs(outside) do archives[#archives + 1] = archive end
	return archives
end

--- The arguments that link the objects instead of compiling the sources.
---@param sorted lde.build.Arguments
---@param objects string[]
---@return string[]
local function getLinkArguments(sorted, objects)
	const args = {} ---@type string[]
	for index, arg in ipairs(sorted.link) do args[index] = arg end
	for index, place in ipairs(sorted.sourcePlaces) do args[place] = objects[index] end
	args[#args + 1] = "-o"
	args[#args + 1] = sorted.output
	return args
end

--- WebAssembly has no shared libraries. What is made instead is one object file with everything in it.
---@param output string
---@param objects string[]
---@param given string[]
---@param archives string[]
---@return string[]
local function getWebLinkArguments(output, objects, given, archives)
	const args = { "-r", "-o", output }
	for _, list in ipairs({ objects, given, { "--whole-archive" }, archives }) do
		for _, arg in ipairs(list) do args[#args + 1] = arg end
	end
	return args
end

---@param options lde.build.Options
---@param sorted lde.build.Arguments
---@param output string
---@param processOptions process.Options
---@param webLinker string?
---@return lde.build.Job
local function startLibrary(options, sorted, output, processOptions, webLinker)
	const file = path.isAbsolute(output) and output or path.join(options.outDir, output)
	const compile = {} ---@type string[]
	for _, flag in ipairs(sorted.compile) do
		-- Code for the web has no address to be independent of: this only makes it slower.
		if not webLinker or flag:lower() ~= "-fpic" then compile[#compile + 1] = flag end
	end
	if not webLinker and not options.isWindows and not hasArgument(compile, "-fPIC") then
		compile[#compile + 1] = "-fPIC"
	end

	const objects = {} ---@type string[]
	for index, object in ipairs(sorted.objects) do
		objects[index] = path.isAbsolute(object) and object or path.join(options.outDir, object)
	end
	const given, archives = library.keep(objects, file, "obj"), getArchives(options, sorted, file)
	const libraries = {} ---@type string[]
	for _, flag in ipairs(sorted.libraries) do libraries[#libraries + 1] = flag end
	for _, archive in ipairs(archives) do libraries[#libraries + 1] = archive end

	---@param compiled string[]
	---@return string[]
	local function getArguments(compiled)
		if webLinker then return getWebLinkArguments(file, compiled, given, archives) end
		return getLinkArguments(sorted, compiled)
	end

	return library.start({
		output = file,
		compiler = options.compiler,
		linker = webLinker,
		process = processOptions,
		wrap = options.wrap,
		compile = compile,
		sources = sorted.sources,
		objects = given,
		libraries = libraries,
		getLinkArguments = getArguments,
	})
end

---@param options lde.build.Options
---@param args string[]
---@param processOptions process.Options
---@return boolean isDone
---@return string stdout
---@return string stderr
local function runAsGiven(options, args, processOptions)
	const code, stdout, stderr = launch.exec(options, options.compiler, args, processOptions)
	const output, messages = stdout or "", stderr or ""
	if code == 0 then return true, output, messages end
	-- A compiler which ran says why it failed. If it could not start, only Windows gives a reason.
	if code ~= nil and (messages .. output):find("%S") then return false, output, messages end
	const reason = code == nil and messages ~= "" and " (" .. messages .. ")" or ""
	return false, "", "could not run the C compiler `" .. options.compiler .. "`" .. reason
		.. ". Install gcc or clang, or set CC to the compiler to use."
end

---@param options lde.build.Options
---@param args string[]
---@return boolean isDone
---@return string stdout
---@return string stderr
function compiler.run(options, args)
	const webLinker = options.ensureWasm and options.ensureWasm() or nil
	const all = complete(options, args, webLinker ~= nil)
	const processOptions = {
		cwd = options.outDir, env = getVariables(options.compiler), stdout = "pipe", stderr = "pipe",
	}
	const sorted = arguments.sort(all)
	if not sorted.isLibrary then return runAsGiven(options, all, processOptions) end
	if not webLinker and not hasArgument(all, STUB) then
		const stub = path.join(options.getLuajitDir(), "lib", STUB)
		all[#all + 1], sorted.link[#sorted.link + 1] = stub, stub
	end

	const hasInput = #sorted.sources + #sorted.objects + #sorted.archives > 0
	if sorted.output and hasInput then
		const isStarted, job = pcall(startLibrary, options, sorted, sorted.output, processOptions, webLinker)
		if isStarted and job:finish() then return true, job.stdout, job.stderr end
		if webLinker then return false, "", isStarted and job.stderr or tostring(job) end
	end
	-- There may be flags which only make sense together, so the command as it was given has the last word.
	return runAsGiven(options, all, processOptions)
end

return compiler

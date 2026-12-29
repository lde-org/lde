--- `build:cc`: runs the C compiler with whatever the build script gives it.
const fs = require("fs")
const path = require("path")

const arguments = require("lde-build.arguments")
const depfile = require("lde-build.depfile")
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
	all[1] = options.targetFlag
	local needsLuajit = false
	for _, arg in ipairs(args) do
		all[#all + 1] = arg
		needsLuajit = needsLuajit or arg == "-lluajit"
	end
	-- The compiler for the web has the headers already. Elsewhere, those of the package count more, and those of the system
	-- less: they may be of Lua 5.4.
	if not isWeb and arguments.hasCSource(args) then
		all[#all + 1] = "-isystem"
		all[#all + 1] = path.join(options.getLuajitDir(), "include")
	end
	if needsLuajit and not isWeb then all[#all + 1] = "-L" .. path.join(options.getLuajitDir(), "lib") end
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
---@return string[] depfiles # Which are there when it is done.
local function startLibrary(options, sorted, output, processOptions, webLinker)
	const depfiles = {} ---@type string[]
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

	const job = library.start({
		output = file,
		compiler = options.compiler,
		linker = webLinker,
		process = processOptions,
		wrap = options.wrap,
		store = options.store,
		compile = compile,
		getExtraFlags = function(source, object)
			const list = object .. ".d"
			if not depfile.isPossible(compile, source) then
				if path.extension(source) ~= "s" then options.usage:everything() end
				return {}
			end
			depfiles[#depfiles + 1] = list
			return depfile.flags(list)
		end,
		sources = sorted.sources,
		objects = given,
		libraries = libraries,
		getLinkArguments = getArguments,
	})
	return job, depfiles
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

--- For what is not a library. One source is what the compiler can write a list for.
---@param options lde.build.Options
---@param sorted lde.build.Arguments
---@param args string[]
---@param processOptions process.Options
---@return boolean isDone
---@return string stdout
---@return string stderr
local function runNoting(options, sorted, args, processOptions)
	const source = sorted.sources[1]
	if not source then return runAsGiven(options, args, processOptions) end
	const list = path.join(options.outDir, ".lde-headers.d")
	const isPossible = #sorted.sources == 1 and depfile.isPossible(args, source)
	const all = isPossible and depfile.flags(list) or {}
	for _, arg in ipairs(args) do all[#all + 1] = arg end
	const isDone, stdout, stderr = runAsGiven(options, all, processOptions)
	if isDone and not (isPossible and depfile.note(options.usage, list, options.outDir)) then options.usage:everything() end
	fs.delete(list)
	return isDone, stdout, stderr
end

--- The objects of `-c`: what `-o` says, or for several sources what a compiler calls them in the directory it runs in. nil
--- if two sources have the same name, or if there is more to do than that.
---@param args string[]
---@param sorted lde.build.Arguments
---@return string[]?
local function getObjects(args, sorted)
	const count = #sorted.sources
	if not sorted.isObjectOnly or count == 0 or sorted.output and count > 1 or not depfile.isPossible(args, "") then return nil end
	for _, arg in ipairs(args) do
		if arg == "-E" or arg == "-S" or arg == "-x" then return nil end
	end
	if sorted.output then return { sorted.output } end
	const objects, isTaken = {}, {} ---@type string[], table<string, true>
	for index, source in ipairs(sorted.sources) do
		const object = path.basename(source):gsub("%.%w+$", "") .. ".o"
		if isTaken[object] then return nil end
		objects[index], isTaken[object] = object, true
	end
	return objects
end

--- A compiler takes one source after the other. This starts one for each, as many as there are processors.
---@param options lde.build.Options
---@param sorted lde.build.Arguments
---@param objects string[]
---@param processOptions process.Options
---@return boolean isDone
---@return string stdout
---@return string stderr
local function compileObjects(options, sorted, objects, processOptions)
	const depfiles = {} ---@type string[]
	const job = library.start({
		output = options.outDir, compiled = objects, compiler = options.compiler, process = processOptions, wrap = options.wrap, store = options.store,
		variables = options.variables, compile = sorted.compile, sources = sorted.sources, libraries = {},
		getExtraFlags = function(source, object)
			if not depfile.isPossible({}, source) then return {} end
			depfiles[#depfiles + 1] = path.isAbsolute(object) and object .. ".d" or path.join(options.outDir, object .. ".d")
			return depfile.flags(object .. ".d")
		end,
	})
	const isDone = job:finish()
	for _, list in ipairs(depfiles) do
		if isDone and not depfile.note(options.usage, list, options.outDir) then options.usage:everything() end
		fs.delete(list)
	end
	return isDone, job.stdout, job.stderr
end

---@param options lde.build.Options
---@param args string[]
---@return boolean isDone
---@return string stdout
---@return string stderr
function compiler.run(options, args)
	depfile.noteArguments(options.usage, args, options.outDir)
	const webLinker = options.ensureWasm and options.ensureWasm() or nil
	const all = complete(options, args, webLinker ~= nil)
	const processOptions = { ---@type process.Options
		cwd = options.outDir, env = getVariables(options.compiler), stdout = "pipe", stderr = "pipe",
	}
	const sorted = arguments.sort(all)
	const objects = getObjects(all, sorted)
	if objects then
		const isDone, stdout, stderr = compileObjects(options, sorted, objects, processOptions)
		-- One which could not be started is explained below.
		if isDone or #objects > 1 then return isDone, stdout, stderr end
	end
	if not sorted.isLibrary then return runNoting(options, sorted, all, processOptions) end
	if not webLinker and not hasArgument(all, STUB) then
		const stub = path.join(options.getLuajitDir(), "lib", STUB)
		all[#all + 1], sorted.link[#sorted.link + 1] = stub, stub
	end

	const hasInput = #sorted.sources + #sorted.objects + #sorted.archives > 0
	if sorted.output and hasInput then
		const isStarted, job, depfiles = pcall(startLibrary, options, sorted, sorted.output, processOptions, webLinker)
		if isStarted and job:finish() then
			for _, list in ipairs(depfiles) do
				if not depfile.note(options.usage, list, options.outDir) then options.usage:everything() end
				fs.delete(list)
			end
			return true, job.stdout, job.stderr
		end
		if webLinker then return false, "", isStarted and job.stderr or tostring(job) end
	end
	-- There may be flags which only make sense together, so the command as it was given has the last word.
	return runNoting(options, sorted, all, processOptions)
end

return compiler

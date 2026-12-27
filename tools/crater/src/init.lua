--- Installs the most popular rocks with lde and with LuaRocks, and compares what comes out. See README.md.
const env = require("env")
const fs = require("fs")
const harness = require("harness")
const jail = require("harness.jail")
const json = require("json")
const path = require("path")
const process = require("process")

const corpus = require("crater.corpus")
const Display = require("crater.display")
const install = require("crater.install")
const rock = require("crater.rock")

const DEFAULT_COUNT = 500
const USAGE = [[
Usage: lde run -- [<rock>...] [options]

  --lde <file>      The lde to try out (default: the one that runs this)
  --count <number>  Only the most popular ones (default: 500)
  --jobs <number>   How many at the same time (default: one for each processor)
  --sysroot <dir>   A directory with usr/, which lies over the one of the system: for headers of libraries
  --dir <dir>       Where to work (default: a new one in the temporary directory). What was downloaded
                    stays there for the next time
  --update <number> Read luarocks.org again, and keep this many rocks in rocks.txt]]

---@class crater.Arguments
---@field names string[]
---@field options table<string, string>

---@param words string[]
---@return crater.Arguments
local function parse(words)
	const names, options = {}, {} ---@type string[], table<string, string>
	local index = 1
	while index <= #words do
		const word = assert(words[index])
		const option = word:match("^%-%-(%a+)$")
		if option then
			index += 1
			options[option] = words[index] or error(word .. " needs a value\n" .. USAGE, 0)
		else
			names[#names + 1] = word
		end
		index += 1
	end
	return { names = names, options = options }
end

---@param file string
---@return string
local function find(file)
	if file:find("/") then return path.resolve(assert(env.cwd()), file) end
	for dir in (env.var("PATH") or ""):gmatch("[^:]+") do
		if fs.exists(path.join(dir, file)) then return path.join(dir, file) end
	end
	error(file .. " is not in PATH", 0)
end

---@return string
local function getOwnId()
	const file = assert(io.open("/proc/self/stat")) ---@cast file file*
	const id = (file:read("*a") or ""):match("^%d+")
	file:close()
	return assert(id)
end

---@return integer
local function countProcessors()
	const _, output = process.exec("nproc", {})
	return tonumber(output) or 4
end

---@param words string[]
local function main(words)
	const arguments = parse(words)
	const options = arguments.options
	if options.update then return corpus.update(tonumber(options.update) or 1000) end
	if not jail.isPossible() then error("crater runs code of strangers, so it needs Linux with bubblewrap (bwrap)", 0) end

	const cwd = assert(env.cwd())
	const root = options.dir and path.resolve(cwd, options.dir) or path.join(env.tmpdir(), "lde-crater")
	const runningFile = path.join(root, "running")
	const running = fs.read(runningFile)
	if running and fs.exists("/proc/" .. running) then
		error("crater is already running in " .. root .. ". Choose another place with --dir", 0)
	end
	-- With nothing from the last time, everything is downloaded and built by the lde which is tried out.
	if not options.dir then fs.rmdir(root) end
	fs.mkdirAll(root)
	assert(fs.write(runningFile, getOwnId()))
	const rocks = {} ---@type string[]
	for _, name in ipairs(arguments.names) do rocks[#rocks + 1] = name end
	if #rocks == 0 then
		for index, entry in ipairs(corpus.read()) do
			if index <= (tonumber(options.count) or DEFAULT_COUNT) then rocks[index] = entry.name end
		end
	end
	const reports = {} ---@type crater.Report[]
	const lde = options.lde and find(options.lde) or assert(env.execPath())
	const sysroot = options.sysroot and path.resolve(cwd, options.sysroot) or nil
	const jobs = tonumber(options.jobs) or countProcessors()
	print(("%d rocks, %d at the same time, in %s"):format(#rocks, jobs, root))
	print("Checking that lde and LuaRocks work here ...")
	const first = { root = root, dir = path.join(root, "first"), lde = lde, sysroot = sysroot } ---@type crater.Place
	harness.each({ first }, 1, install.prepare)
	const display = Display.new(#rocks)
	harness.each(rocks, jobs, function(name)
		const place = { root = root, dir = path.join(root, "rocks", name), lde = lde, sysroot = sysroot } ---@type crater.Place
		display:begin(name)
		const report = rock.try(place, name)
		reports[#reports + 1] = report
		display:finish(report)
		-- What is worse stays there to look at.
		if report.verdict ~= "worse" then fs.rmdir(place.dir) end
		assert(fs.write(path.join(root, "reports.json"), json.encode(reports)))
	end, || -> display:tick())

	const isFine = display:close()
	fs.delete(runningFile)
	print("Everything is in " .. path.join(root, "reports.json"))
	-- More than a gigabyte of downloads.
	if not options.dir then fs.rmdir(path.join(root, "home")) end
	if not isFine then os.exit(1) end
end

-- It takes minutes, also if a file or a pipe gets the output.
io.stdout:setvbuf("line")
const isDone, err = pcall(main, { ... })
if not isDone then
	io.stderr:write(tostring(err), "\n")
	os.exit(2)
end

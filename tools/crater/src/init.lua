--- Installs the most popular rocks with lde and with LuaRocks, and compares what comes out. See README.md.
const ansi = require("ansi")
const env = require("env")
const fs = require("fs")
const harness = require("harness")
const jail = require("harness.jail")
const json = require("json")
const path = require("path")

const corpus = require("crater.corpus")
const install = require("crater.install")
const rock = require("crater.rock")

const COLORS = { same = "green", better = "green", broken = "gray", worse = "red" } ---@type table<crater.Verdict, ansi.Style>
const USAGE = [[
Usage: lde run -- [<rock>...] [options]

  --lde <file>      The lde to try out (default: the one in PATH)
  --count <number>  Only the most popular ones
  --jobs <number>   How many at the same time (default: 6)
  --sysroot <dir>   A directory with usr/, which lies over the one of the system: for headers of libraries
  --dir <dir>       Where to work (default: .crater)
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

---@param report crater.Report
---@param done integer
---@param count integer
local function show(report, done, count)
	const line = ("%4d/%d  %-7s %s %s  %d/%d modules  %.1f s"):format(done, count, report.verdict, report.name, report.version or "",
		report.modules, report.tested, report.seconds)
	print(ansi.colorize(COLORS[report.verdict] or "white", line))
	local count = 0
	for _, difference in ipairs(report.differences) do
		if difference.verdict == "worse" then
			count += 1
			-- One reason breaks many modules.
			if count == 1 then
				print("        " .. difference.what)
				print("          lde:      " .. difference.lde:gsub("%s+", " "):sub(-300))
				print("          luarocks: " .. (difference.luarocks == "" and "works" or difference.luarocks:gsub("%s+", " "):sub(-100)))
			end
		end
	end
	if count > 1 then print(("        and %d more"):format(count - 1)) end
end

---@param words string[]
local function main(words)
	const arguments = parse(words)
	const options = arguments.options
	if options.update then return corpus.update(tonumber(options.update) or 1000) end
	if not jail.isPossible() then error("crater runs code of strangers, so it needs Linux with bubblewrap (bwrap)", 0) end

	const root = path.resolve(assert(env.cwd()), options.dir or ".crater")
	const rocks = {} ---@type string[]
	for _, name in ipairs(arguments.names) do rocks[#rocks + 1] = name end
	if #rocks == 0 then
		for index, entry in ipairs(corpus.read()) do
			if index <= (tonumber(options.count) or math.huge) then rocks[index] = entry.name end
		end
	end
	install.prepare(root)

	const reports, counts = {}, { same = 0, better = 0, broken = 0, worse = 0 } ---@type crater.Report[], table<crater.Verdict, integer>
	const lde = find(options.lde or "lde")
	harness.each(rocks, tonumber(options.jobs) or 6, function(name)
		const place = { root = root, dir = path.join(root, "rocks", name), lde = lde, sysroot = options.sysroot and path.resolve(assert(env.cwd()), options.sysroot) or nil } ---@type crater.Place
		const report = rock.try(place, name)
		reports[#reports + 1] = report
		counts[report.verdict] = (counts[report.verdict] or 0) + 1
		show(report, #reports, #rocks)
		-- What is worse stays there to look at.
		if report.verdict ~= "worse" then fs.rmdir(place.dir) end
		assert(fs.write(path.join(root, "reports.json"), json.encode(reports)))
	end)

	print(("\n%d the same, %d better, %d work in neither way, %d worse"):format(counts.same, counts.better, counts.broken, counts.worse))
	print("Everything is in " .. path.join(root, "reports.json"))
	if counts.worse > 0 then os.exit(1) end
end

-- It takes minutes, also if a file or a pipe gets the output.
io.stdout:setvbuf("line")
const isDone, err = pcall(main, { ... })
if not isDone then
	io.stderr:write(tostring(err), "\n")
	os.exit(2)
end

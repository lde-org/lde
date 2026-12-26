--- Runs lde with random command lines in random projects. Whatever is wrong with them, lde has to say so in its own
--- words: neither with a crash, nor with a trace of the stack, nor without an end.
const env = require("env")
const fs = require("fs")
const harness = require("harness")
const jail = require("harness.jail")
const path = require("path")

const getCommand = require("fuzz.command")
const project = require("fuzz.project")
const Random = require("fuzz.random")

const USAGE = [[
Usage: lde run -- [options]

  --lde <file>      The lde to try out (default: the one in PATH)
  --seed <number>   Where to begin (default: from the clock)
  --count <number>  How many projects (default: 200)
  --jobs <number>   How many at the same time (default: 8)
  --dir <dir>       Where to work (default: .fuzz)]]

const LIMIT_SECONDS = 60

---@param words string[]
---@return table<string, string>
local function parse(words)
	const options = {} ---@type table<string, string>
	for index = 1, #words, 2 do
		const name = (words[index] or ""):match("^%-%-(%l+)$")
		if not name or not words[index + 1] then error(USAGE, 0) end
		options[name] = assert(words[index + 1])
	end
	return options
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

--- What a program that is told to fail may do as well: it is run by lde, but it is not lde.
const OWN_TRACES = { "--lua", "repl" }

---@param result harness.Result
---@param words string[]
---@return string? # What is wrong with it.
local function judge(result, words)
	if result.isTimeout then return "no end" end
	const text = result.output .. result.errors
	if text:find("lde crashed", 1, true) then return "crash" end
	if not result.code or result.code >= 128 then return "killed" end
	for _, word in ipairs(OWN_TRACES) do
		for _, given in ipairs(words) do
			if given == word then return nil end
		end
	end
	if text:find("stack traceback", 1, true) then return "a trace of the stack" end
	return nil
end

---@param words string[]
---@return string
local function quote(words)
	const quoted = {} ---@type string[]
	for index, word in ipairs(words) do quoted[index] = word:find("^[%w%-%./:]+$") and word or "'" .. word:gsub("'", "'\\''") .. "'" end
	return "lde " .. table.concat(quoted, " ")
end

---@param words string[]
local function main(words)
	const options = parse(words)
	if not jail.isPossible() then error("Random commands are only safe within bubblewrap (bwrap), on Linux", 0) end
	const root = path.resolve(assert(env.cwd()), options.dir or ".fuzz")
	const lde, first = find(options.lde or "lde"), tonumber(options.seed) or os.time()
	const seeds = {} ---@type integer[]
	for index = 1, tonumber(options.count) or 200 do seeds[index] = first + index - 1 end
	-- There is no network, and nothing can be compiled without LuaJIT.
	const luajit = path.join(assert(env.var("HOME")), ".lde", "luajit")
	const reads = fs.isdir(luajit) and { [path.join("home", ".lde", "luajit")] = luajit } or {}
	print(("Seeds %d to %d"):format(first, first + #seeds - 1))

	local commands, findings = 0, 0
	const codes, messages = {}, {} ---@type table<string, integer>, table<string, integer>
	harness.each(seeds, tonumber(options.jobs) or 8, function(seed)
		const random, dir = Random.new(seed), path.join(root, tostring(seed))
		fs.rmdir(dir)
		fs.mkdirAll(path.join(dir, "home"))
		project.create(random, dir)
		const log = {} ---@type string[]
		local isFine = true
		for _ = 1, random:number(2, 7) do
			const change = random:chance(20) and project.disturb(random, dir)
			if change then log[#log + 1] = "# " .. change end
			const line = getCommand(random)
			const program, args = jail.wrap({ dir = dir, programs = { lde = lde }, isOffline = true, reads = reads, variables = { NO_COLOR = "1", USER = "x" } }, "lde", line)
			const result = harness.exec(program, args, { cwd = path.join(dir, "app"), seconds = LIMIT_SECONDS })
			commands += 1
			const code = tostring(result.code)
			codes[code] = (codes[code] or 0) + 1
			log[#log + 1] = quote(line)
			-- Most should get far, so what stops them all has to be seen.
			const message = (result.errors:match("error: ([^\n]*)") or ""):gsub("'[^']*'", "'…'"):gsub("/%S+", "/…"):sub(1, 90)
			if message ~= "" then messages[message] = (messages[message] or 0) + 1 end
			const problem = judge(result, line)
			if problem then
				findings += 1
				isFine = false
				print(("\nSeed %d: %s\n%s\n%s"):format(seed, problem, table.concat(log, "\n"), (result.errors .. result.output):sub(1, 1500)))
				break
			end
		end
		if isFine then fs.rmdir(dir) end
	end)

	const common = {} ---@type string[]
	for message in pairs(messages) do common[#common + 1] = message end
	table.sort(common, |one, other| -> (messages[one] or 0) > (messages[other] or 0))
	print("\nThe most common errors:")
	for index = 1, math.min(#common, 25) do print(("%6d  %s"):format(messages[assert(common[index])] or 0, common[index])) end

	const counts = {} ---@type string[]
	for code, count in pairs(codes) do counts[#counts + 1] = code .. ": " .. count end
	table.sort(counts)
	print(("\n%d commands, %d findings. Exit codes: %s"):format(commands, findings, table.concat(counts, ", ")))
	if findings > 0 then os.exit(1) end
end

-- It takes minutes, also if a file or a pipe gets the output.
io.stdout:setvbuf("line")
const isDone, err = pcall(main, { ... })
if not isDone then
	io.stderr:write(tostring(err), "\n")
	os.exit(2)
end

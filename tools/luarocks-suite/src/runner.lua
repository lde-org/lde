--- Gets the tests of LuaRocks, puts itself in the place of `luarocks`, and says what came out.
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")

const RELEASE = "v3.13.0"
const SPECS = { "build", "install", "make", "deps", "remove", "test", "external", "loader", "quick" }

const USAGE = [[
Usage: lde run -- [<spec>...] [options]

  <spec>        Which of them: build install make deps remove test external loader quick
  --lde <file>  The lde to try out (default: the one that runs this)
  --dir <dir>   Where to work (default: in the temporary directory)
  --verbose     Print all that the tests print]]

--- For the file in which the tests start `luarocks`.
const PATCH = [[
local suiteLog = os.getenv("LDE_SUITE_LOG")
local function suiteWrite(line)
   local file = assert(io.open(suiteLog, "a"))
   file:write((line:gsub("%s+", " ")), "\n")
   file:close()
end
-- For those which name their variables before the test starts.
function test_env.suite_variables()
   local all = { LDE_SUITE_TEST = "1" }
   for name, value in pairs(test_env.env_variables) do all[name] = value end
   return all
end
local busted = require("busted")
busted.subscribe({ "test", "start" }, function(element, parent)
   test_env.env_variables.LDE_SUITE_TEST = "1"
   suiteWrite("TEST " .. (parent and parent.name or "") .. " / " .. element.name)
   return nil, true
end)
busted.subscribe({ "test", "end" }, function(_, _, status)
   test_env.env_variables.LDE_SUITE_TEST = nil
   suiteWrite("END " .. status)
   return nil, true
end)
for _, kind in ipairs({ "failure", "error" }) do
   busted.subscribe({ kind }, function(_, _, message)
      suiteWrite("WHY " .. tostring(type(message) == "table" and message.message or message))
      return nil, true
   end)
end
]]

const CONFIG = [[
return { default = {
   output = "plainTerminal", helper = "spec.util.test_env", Xhelper = "lua=%s,lua_dir=%s", lpath = "./?.lua;./src/?.lua",
   ["exclude-pattern"] = "sum_spec", ["auto-insulate"] = false,
} }
]]

--- Where lde is another program on purpose. The name of the test, and why.
const DIFFERENT = {
	["namespaced dependency"] = "namespaces need the real server",
	["synthesizes external_dependencies"] = "the linker says that the library is missing",
	["version of Lua is not provided for old format"] = "it is provided for all formats",
	["dependency directory is provided as variable"] = "it is, but the directory is one of lde",
	["ambiguous rockspec"] = "the name of the file does not matter",
	["respects luarocks.lock when present"] = "there is lde.lock",
	["mixed deploy types"] = "all modules are in one directory",
	["make order sys"] = "it needs the test before it, which has --deps-mode",
	["is not a string"] = "the message has other words",
	["fails when given invalid argument"] = "the message has other words",
	["using --no-doc"] = "documentation is not installed",
	["already installed"] = "the message has other words",
	["break dependencies"] = "nothing is removed that another rock needs",
	["behaves as luarocks make"] = "nothing is written beside the source",
	["tree is locked"] = "there is another lock",
} ---@type table<string, string>

---@param name string
---@return string?
local function getDifference(name)
	for part, reason in pairs(DIFFERENT) do
		if name:find(part, 1, true) then return reason end
	end
	return nil
end

---@class suite.Result
---@field name string
---@field status string
---@field usesLde boolean
---@field unknown string?
---@field why string?

---@param text string
---@param from string
---@param to string
---@return string
local function replace(text, from, to)
	const first, last = text:find(from, 1, true)
	return text:sub(1, assert(first, "the tests of LuaRocks have changed: " .. from) - 1) .. to .. text:sub(assert(last) + 1)
end

---@param program string
---@param words string[]
---@param options process.Options?
local function run(program, words, options)
	const code, output, errors = process.exec(program, words, options)
	if code ~= 0 then error(program .. " " .. table.concat(words, " ") .. " failed:\n" .. (output or "") .. (errors or ""), 0) end
end

--- A server of the tests has this one, and many others have it as well.
const PORT, OWN_PORT = "localhost:8080", "localhost:28080"

---@param source string
---@param lua string
local function prepare(source, lua)
	if not fs.isdir(source) then
		run("git", { "-c", "advice.detachedHead=false", "clone", "-q", "--depth", "1", "-b", RELEASE, "https://github.com/luarocks/luarocks", source })
	end
	run("git", { "checkout", "-q", "." }, { cwd = source })
	run("git", { "clean", "-qfdx" }, { cwd = source })
	for found in fs.scan(path.join(source, "spec"), "**") do
		const place = path.join(source, "spec", found)
		const text = found:find("%.lua$") and fs.read(place) or found:find("%.rockspec$") and fs.read(place)
		if text and text:find(PORT, 1, true) then assert(fs.write(place, (text:gsub(PORT, OWN_PORT)))) end
	end
	const server = path.join(source, "spec", "util", "mock-server.lua")
	assert(fs.write(server, (assert(fs.read(server)):gsub("8080", "28080"))))
	assert(fs.write(path.join(source, ".busted"), CONFIG:format(lua, path.dirname(lua))))
	-- Some tests are written in a language of their own, and start it from there.
	const quick = path.join(source, "spec", "util", "quick.lua")
	assert(fs.write(quick, replace(assert(fs.read(quick)),
		'test_env.execute_helper(test_env.Q(test_env.testing_paths.lua) .. coverage .. " " .. test_env.testing_paths.src_dir .. "/bin/luarocks", false, test_env.env_variables)',
		'test_env.execute_helper(test_env.Q(os.getenv("LDE_SUITE_COMMAND")), false, test_env.suite_variables())')))
	const file = path.join(source, "spec", "util", "test_env.lua")
	local text = assert(fs.read(file))
	text = replace(text, "   cmd_prefix = P(cmd_prefix)\n",
		"   if cmd_name == \"luarocks\" then cmd_prefix = Q(os.getenv(\"LDE_SUITE_COMMAND\")) else cmd_prefix = P(cmd_prefix) end\n")
	text = replace(text, "\nreturn test_env\n", "\n" .. PATCH .. "\nreturn test_env\n")
	assert(fs.write(file, text))
end

---@param log string
---@return suite.Result[]
local function read(log)
	const results = {} ---@type suite.Result[]
	for line in (fs.read(log) or ""):gmatch("[^\n]+") do
		const kind, rest = line:match("^(%u+) ?(.*)$")
		const last = results[#results]
		if kind == "TEST" then
			results[#results + 1] = { name = rest, status = "no end", usesLde = false }
		elseif last and kind == "LDE" then
			last.usesLde = true
		elseif last and kind == "NA" then
			last.unknown = last.unknown or rest
		elseif last and kind == "WHY" then
			last.why = last.why or rest
		elseif last and kind == "END" then
			last.status = rest
		end
	end
	return results
end

---@param results suite.Result[]
---@return integer failures
local function report(results)
	const groups = { passed = {}, failed = {}, unknown = {}, other = {} } ---@type table<string, suite.Result[]>
	for _, result in ipairs(results) do
		const isFine = result.status == "success"
		if not isFine then result.unknown = result.unknown or getDifference(result.name) end
		const group = result.unknown and "unknown" or not result.usesLde and "other" or isFine and "passed" or "failed"
		table.insert(assert(groups[group]), result)
	end
	const reasons = {} ---@type table<string, integer>
	for _, result in ipairs(groups.unknown or {}) do
		const reason = result.unknown or ""
		reasons[reason] = (reasons[reason] or 0) + 1
	end
	for reason, count in pairs(reasons) do print(("  %3d  lde has no or another way: %s"):format(count, reason)) end
	for _, result in ipairs(groups.failed or {}) do print("FAIL " .. result.name .. "\n     " .. (result.why or ""):sub(1, 300)) end
	print(("%d passed, %d failed, %d are different on purpose, %d never got to lde"):format(
		#(groups.passed or {}), #(groups.failed or {}), #(groups.unknown or {}), #(groups.other or {})))
	return #(groups.failed or {})
end

---@param words string[]
---@return integer
return function(words)
	const specs, options = {}, {} ---@type string[], table<string, string>
	local index = 1
	while index <= #words do
		const word = assert(words[index])
		if word == "--verbose" then
			options.verbose = "yes"
		elseif word == "--lde" or word == "--dir" then
			index += 1
			options[word:sub(3)] = words[index] or error(USAGE, 0)
		elseif word:sub(1, 1) == "-" then
			print(USAGE)
			return 2
		else
			specs[#specs + 1] = word
		end
		index += 1
	end

	const cwd = assert(env.cwd())
	const root = options.dir and path.resolve(cwd, options.dir) or path.join(env.tmpdir(), "lde-luarocks-suite")
	const lde = options.lde and path.resolve(cwd, options.lde) or assert(env.execPath())
	const source, log = path.join(root, "luarocks"), path.join(root, "log")
	const extension = jit.os == "Windows" and ".exe" or ""
	const command = path.join(root, "luarocks-stand-in" .. extension)
	fs.mkdirAll(root)
	-- lde makes it for the programs which want an interpreter. LuaRocks itself runs with it here.
	const lua = path.join(assert(env.var("LDE_HOME") or path.join(env.var("HOME") or env.var("USERPROFILE") or "", ".lde")), "lua", "lua" .. extension)
	prepare(source, lua)
	fs.write(log, "")
	run(lde, { "compile", "--outfile", command }, { cwd = cwd })

	const files = {} ---@type string[]
	for _, name in ipairs(#specs > 0 and specs or SPECS) do files[#files + 1] = "spec/" .. name .. "_spec.lua" end
	const home = path.join(root, "home")
	fs.mkdirAll(home)
	const arguments = { "test" }
	for _, file in ipairs(files) do arguments[#arguments + 1] = file end
	-- Not through a pipe: the tests leave a server behind, which would hold it.
	const stdio = options.verbose and "inherit" or "null" ---@type process.Stdio
	process.exec(lde, arguments, { cwd = source, stdout = stdio, stderr = stdio, env = {
		LDE_SUITE_LOG = log, LDE_SUITE_COMMAND = command, LDE_SUITE_SOURCE = source, LDE_SUITE_LUA = lua, LDE_SUITE_LDE = lde,
		LDE_SUITE_HOME = home, LDE_TRUST = "1", NO_COLOR = "1",
	} })
	const results = read(log)
	if #results == 0 then error("no test ran. --verbose says why", 0) end
	const failures = report(results)
	print("Everything is in " .. root)
	return failures == 0 and 0 or 1
end

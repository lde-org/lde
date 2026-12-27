--- What the tests start instead of `luarocks`: it says the same with the commands of lde.
const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")
const process = require("process")

const server = require("luarocks-suite.server")
const Tree = require("luarocks-suite.tree")

--- They read or pack files, and lde has nothing to do with that.
const OF_LUAROCKS = {
	download = true, unpack = true, pack = true, show = true, list = true, which = true, doc = true, path = true, config = true,
	lint = true, search = true, write_rockspec = true, new_version = true, upload = true, init = true, purge = true,
} ---@type table<string, true>
const OF_LDE = { install = true, build = true, make = true, remove = true, test = true } ---@type table<string, true>

--- What `lde` has no counterpart for. Without it the test would say nothing.
const UNKNOWN_OPTIONS = {
	"deps-mode", "nodeps", "keep", "pin", "pack-binary-rock", "no-manifest", "namespace", "only-sources", "force-lock", "branch",
	"no-doc", "force-fast", "prepare", "check-lua-versions", "sign", "verify", "local", "global",
}
const WITH_VALUE = { tree = true, server = true, ["only-server"] = true, ["deps-mode"] = true, ["lua-version"] = true, branch = true, namespace = true, ["only-sources"] = true } ---@type table<string, true>

---@class suite.Arguments
---@field command string
---@field words string[]
---@field options table<string, string>
---@field variables table<string, string>

---@param text string
local function log(text)
	const file = assert(io.open(assert(env.var("LDE_SUITE_LOG")), "a")) ---@cast file file*
	file:write(text:gsub("%s+", " "), "\n")
	file:close()
end

---@param words string[]
---@return suite.Arguments
local function parse(words)
	const result = { command = "", words = {}, options = {}, variables = {} } ---@type suite.Arguments
	local index = 1
	while index <= #words do
		const word = assert(words[index])
		const name, value = word:match("^%-%-([^=]+)=?(.*)$")
		const variable, content = word:match("^([%u%d_]+)=(.*)$")
		if name then
			const hasNext = WITH_VALUE[name] and not word:find("=", 1, true)
			if hasNext then index += 1 end
			result.options[name] = hasNext and (words[index] or "") or value
		elseif variable then
			result.variables[variable] = content
		else
			result.words[#result.words + 1] = word
		end
		index += 1
	end
	return result
end

---@param program string
---@param words string[]
---@param options process.Options?
---@return integer
local function run(program, words, options)
	const child, err = process.spawn(program, words, { cwd = options?.cwd, env = options?.env, stdout = "inherit", stderr = "inherit" })
	if not child then error("cannot start " .. program .. ": " .. tostring(err), 0) end
	return child:wait() or 1
end

---@param words string[]
---@param program string?
---@return integer
local function luarocks(words, program)
	const all = { path.join(assert(env.var("LDE_SUITE_SOURCE")), "src", "bin", program or "luarocks") }
	for _, word in ipairs(words) do all[#all + 1] = word end
	return run(assert(env.var("LDE_SUITE_LUA")), all)
end

---@param words string[]
---@param cwd string?
---@param variables table<string, string>?
---@return integer
local function lde(words, cwd, variables)
	log("LDE " .. table.concat(words, " "))
	const all = { NO_COLOR = "1", LDE_TRUST = "1", LDE_HOME = assert(env.var("LDE_SUITE_HOME")) }
	for name, value in pairs(variables or {}) do all[name] = value end
	-- The tests run in `lde test`, with compilers which belong to another home.
	if jit.os ~= "Windows" then all.PATH = (env.var("PATH") or ""):gsub("[^:]*/shims%-%x+:?", "") end
	return run(assert(env.var("LDE_SUITE_LDE")), words, { cwd = cwd, env = all })
end

const config = Tree.evaluate(fs.read(env.var("LUAROCKS_CONFIG") or "") or "") --[[@as { rocks_trees: { name: string, root: string }[], rocks_servers: string[] }]]

---@param options table<string, string>
---@return string
local function getTree(options)
	const wanted = options.tree or "system"
	if wanted == "" then
		io.stderr:write("Error: the tree has no name\n")
		os.exit(1)
	end
	for _, tree in ipairs(config.rocks_trees) do
		if tree.name == wanted then return tree.root end
	end
	return path.resolve(assert(env.cwd()), wanted)
end

---@param options table<string, string>
---@param tree suite.Tree
---@param own string? # A rock or rockspec.
---@return string[]
local function getServers(options, tree, own)
	-- What was installed from a file is still needed when the next one is.
	const kept = path.join(tree.project, "rocks")
	fs.mkdirAll(kept)
	if own then assert(fs.copy(own, path.join(kept, path.basename(own)))) end
	const places = {} ---@type string[]
	for entry in fs.readdir(kept) or || -> nil do places[#places + 1] = path.join(kept, entry.name) end
	if not options["only-server"] then
		for _, place in ipairs(config.rocks_servers) do places[#places + 1] = place end
	end
	places[#places + 1] = options["only-server"] or options.server
	return places
end

--- The rockspec of what lde has installed: it is in the source that was built, or it was read from the server.
---@param name string
---@return suite.Rock?
local function findRock(name)
	const home = assert(env.var("LDE_SUITE_HOME"))
	---@param file string
	---@return suite.Rock?
	local function read(file)
		const text = fs.read(file)
		if not text then return nil end
		const spec = Tree.evaluate(text) --[[@as { package: string, version: string }]]
		return spec.package:lower() == name:lower() and { name = spec.package:lower(), version = spec.version, rockspec = text } or nil
	end
	for _, place in ipairs({ "sources", "rockspecs" }) do
		for file in fs.scan(path.join(home, place), "**") do
			const isSpec = place == "rockspecs" or file:find("%.rockspec$") and not file:find("[/\\].*[/\\]")
			const rock = isSpec and read(path.join(home, place, file))
			if rock then return rock end
		end
	end
	return nil
end

---@param tree suite.Tree
---@param rockspec suite.Rock? # Of a directory which is built as it is.
---@return integer
local function finish(tree, rockspec)
	tree:copyAll(name -> rockspec and name:lower() == rockspec.name and rockspec or findRock(name))
	return luarocks({ "make_manifest", "--local-tree", "--tree=" .. tree.dir }, "luarocks-admin")
end

---@param file string
---@return suite.Rock
local function readRockspec(file)
	const text = assert(fs.read(file), "cannot read " .. file)
	const spec = Tree.evaluate(text) --[[@as { package: string, version: string }]]
	return { name = spec.package:lower(), version = spec.version, rockspec = text }
end

---@param tree suite.Tree
---@param rock suite.Rock
---@return integer
local function installDependencies(tree, rock)
	const spec = Tree.evaluate(rock.rockspec) --[[@as { dependencies: string[]? }]]
	for _, line in ipairs(spec.dependencies or {}) do
		const name, version = line:match("^%s*(%S+)%s*(.-)%s*$")
		if name and name ~= "lua" then tree.dependencies[name] = { luarocks = name, version = version ~= "" and version or nil } end
	end
	tree:save()
	return lde({ "install" }, tree.project)
end

---@param arguments suite.Arguments
---@return integer
local function make(arguments)
	const options, cwd = arguments.options, assert(env.cwd())
	local file = arguments.words[1]
	if not file then
		const found = {} ---@type string[]
		for entry in fs.readdir(cwd) or || -> nil do
			if entry.name:find("rockspec$") then found[#found + 1] = entry.name end
		end
		if #found ~= 1 then
			io.stderr:write("Error: ", #found == 0 and "no rockspec here" or "several rockspecs here", "\n")
			return 1
		end
		file = found[1]
	end
	file = path.resolve(cwd, assert(file))
	if not fs.exists(file) or not file:find("rockspec$") then
		io.stderr:write("Error: ", file, " is no rockspec\n")
		return 1
	end
	const rock, tree = readRockspec(file), Tree.open(getTree(options))
	server.offer(getServers(options, tree))
	local code ---@type integer
	if options["only-deps"] then
		code = installDependencies(tree, rock)
	else
		tree.dependencies[rock.name] = { path = cwd, rockspec = file }
		tree:save()
		code = lde({ "install" }, tree.project, arguments.variables)
	end
	return code ~= 0 and code or finish(tree, not options["only-deps"] and rock or nil)
end

---@param arguments suite.Arguments
---@return integer
local function install(arguments)
	const options, wanted = arguments.options, arguments.words[1]
	if not wanted then
		if arguments.command == "build" then return make(arguments) end
		io.stderr:write("Error: missing argument 'rock'\n")
		return 1
	end
	const tree = Tree.open(getTree(options))
	const isFile = wanted:find("%.rock$") ~= nil or wanted:find("%.rockspec$") ~= nil
	local file = isFile and path.resolve(assert(env.cwd()), (wanted:gsub("^file://", ""))) or nil
	if file and not fs.exists(file) then
		io.stderr:write("Error: there is no ", file, "\n")
		return 1
	end
	const text = file and not options["only-deps"] and file:find("%.rockspec$") and fs.read(file)
	if file and text and text:find("file://", 1, true) then
		-- lde has no such addresses. In a packed rock the source is there already.
		const packed = path.join(assert(env.var("LDE_SUITE_HOME")), "packed")
		fs.rmdir(packed)
		fs.mkdirAll(packed)
		const name, version = server.splitName(path.basename(file))
		-- It packs from another directory.
		const absolute = path.join(packed, path.basename(file))
		assert(fs.write(absolute, (text:gsub("file://([%w_.-]+)", |place| -> "file://" .. path.join(assert(env.cwd()), place):gsub("\\", "/")))))
		const code = luarocks({ "pack", absolute })
		if code ~= 0 or not name or not version then return 1 end
		const rock = name .. "-" .. version .. ".src.rock"
		assert(fs.move(rock, path.join(packed, rock)))
		file = path.join(packed, rock)
	end
	server.offer(getServers(options, tree, file))

	local name, version = wanted, arguments.words[2]
	if file then name, version = server.splitName(path.basename(file)) end
	if not name then
		io.stderr:write("Error: ", wanted, " is not named like a rock\n")
		return 1
	end
	const before = json.encode(tree.dependencies)
	local code ---@type integer
	if options["only-deps"] then
		-- lde reads the rockspec of a rock while it installs that. So this asks for the ones of the rock itself.
		const rock = file and file:find("rockspec$") and readRockspec(file) or nil
		if not rock then
			log("NA --only-deps of a rock")
			return 125
		end
		code = installDependencies(tree, rock)
	else
		tree:save()
		code = lde({ "add", "rocks:" .. name .. (version and "@" .. version or "") }, tree.project, arguments.variables)
		if code == 0 then code = lde({ "install" }, tree.project, arguments.variables) end
	end
	if code ~= 0 then
		tree.dependencies = json.decode(before):unpack() --[[@as table<string, suite.Dependency>]]
		tree:save()
		return code
	end
	return finish(Tree.open(tree.dir))
end

---@param arguments suite.Arguments
---@return integer
local function remove(arguments)
	const tree, name = Tree.open(getTree(arguments.options)), (arguments.words[1] or ""):lower()
	if name == "" or not tree:find(name) then
		io.stderr:write("Error: ", name, " is not installed\n")
		return 1
	end
	const code = lde({ "remove", name }, tree.project)
	if code ~= 0 then return code end
	const installed = lde({ "install" }, tree.project)
	if installed ~= 0 then return installed end
	const finished = finish(Tree.open(tree.dir))
	-- For LuaRocks this is an error, or it breaks the other rock.
	if tree:find(name) then
		log("NA to remove what another rock needs")
		return 125
	end
	return finished
end

---@param words string[]
---@return integer
return function(words)
	const arguments = parse(words)
	const command = table.remove(arguments.words, 1) or ""
	arguments.command = command
	-- Before the first test it only prepares things.
	if not env.var("LDE_SUITE_TEST") or not OF_LDE[command] then return luarocks(words) end
	for _, option in ipairs(UNKNOWN_OPTIONS) do
		if arguments.options[option] then
			log("NA --" .. option)
			return 125
		end
	end
	if (arguments.words[1] or ""):find("^[%w_-]+/[%w_-]+$") then
		log("NA namespaces need the real server")
		return 125
	end
	if command == "make" then return make(arguments) end
	if command == "remove" then return remove(arguments) end
	if command == "test" then return lde({ "test" }) end
	return install(arguments)
end

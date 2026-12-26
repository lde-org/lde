--- Makes up projects: most of them nearly right, as what is wrong everywhere is refused at once.
const fs = require("fs")
const json = require("json")
const path = require("path")

const NAMES = { "app", "one", "two", "three", "ns/four", "json", "fs" }
const VERSIONS = { "0.1.0", "1.0.0", "^1.0.0", ">=1 <2", "*", "", "latest", "1", "~0.1" }

const SOURCES = {
	"return {}\n", "print(...)\nreturn { value = 1 }\n", "error('broken')\n", "error({ code = 1 })\n", "error()\n", "return require('one')\n",
	"return require('missing')\n", "local x = \n", "os.exit(3)\n", "local a = nil\nprint(a.b)\n", "", "\27LJ\2\n", "#!/usr/bin/lua\nreturn 1\n",
	"return function() return ... end\n", "const x = 1\nx = 2\n", "io.stderr:write('x')\nio.stdout:write('\\0')\n", "coroutine.yield()\n",
	"setmetatable(_G, { __index = function(_, name) error(name) end })\n", "package.loaded = nil\nrequire('one')\n", "return require('app')\n",
}
const TESTS = {
	"local test = require('lde-test')\ntest.it('works', function() test.equal(1, 1) end)\n",
	"local test = require('lde-test')\ntest.it('fails', function() test.equal(1, 2) end)\n",
	"local test = require('lde-test')\ntest.it(nil)\n", "local test = require('lde-test')\ntest.it('', function() error({}) end)\n",
	"assert(false)\n", "return 1\n", "describe('a', function() it('b', function() end) end)\n",
}
const BUILDS = {
	"local build = require('lde-build')\nbuild:write('made.lua', 'return 1')\n", "error('no')\n", "return 1\n", "local = 1\n",
	"local build = require('lde-build')\nbuild:write('../out.lua', 'return 1')\n", "local build = require('lde-build')\nbuild:sh('true')\n",
	"local build = require('lde-build')\nbuild:write(nil, nil)\n", "local build = require('lde-build')\nprint(build:feature('x'), build.manifest.name)\n",
	"local build = require('lde-build')\nbuild:cc({ sources = {}, output = 'x' })\n", "os.exit(1)\n", "io.open('/etc/x', 'w'):write('x')\n",
}

const project = {}

---@param random fuzz.Random
---@return unknown
local function getOddValue(random)
	const kind = random:number(1, 7)
	if kind == 1 then return random:text() end
	if kind == 2 then return random:number(-5, 5) end
	if kind == 3 then return random:chance(50) end
	if kind == 4 then return {} end
	if kind == 5 then return { random:text(), random:number(0, 9) } end
	if kind == 6 then return { [random:text()] = random:text() } end
	return { a = { b = { c = {} } } }
end

---@param random fuzz.Random
---@return unknown
local function getDependency(random)
	if random:chance(3) then return getOddValue(random) end
	const target = random:pick({ "../one", "../two", "../three", "../one", "../two", "../three", "../one", "../two", "../app", ".", "../missing", "" })
	const entries = {
		{ path = target }, { path = target }, { path = target }, { version = random:pick(VERSIONS) }, { luarocks = random:pick(NAMES), version = random:pick(VERSIONS) },
		{ git = "../one" }, { git = random:text(), commit = random:text() }, { archive = random:text() }, { path = target, git = "x" }, {},
	} ---@type table<string, unknown>[]
	const entry = random:pick(entries)
	if random:chance(15) then entry.optional = true end
	if random:chance(15) then entry.features = { "x", random:pick(NAMES) } end
	if random:chance(10) then entry[random:pick({ "name", "branch", "sha256", "rockspec", "features", "optional" })] = getOddValue(random) end
	return entry
end

---@param random fuzz.Random
---@param name string
---@return table<string, unknown>
local function getManifest(random, name)
	const manifest = { name = name, version = random:chance(85) and "0.1.0" or random:pick(VERSIONS) } ---@type table<string, unknown>
	const dependencies = {} ---@type table<string, unknown>
	for _ = 1, random:number(0, 2) do
		const other = random:pick({ "one", "two", "three" })
		if random:chance(75) then dependencies[other] = { path = "../" .. other } else dependencies[random:chance(90) and random:pick(NAMES) or random:text()] = getDependency(random) end
	end
	if next(dependencies) or random:chance(20) then manifest[random:chance(80) and "dependencies" or "devDependencies"] = dependencies end
	if random:chance(20) then manifest.scripts = { hi = "echo hi", bad = "exit 7", [random:text()] = random:text() } end
	if random:chance(20) then manifest.features = { default = { "x" }, x = { random:pick(NAMES) }, y = { "x", "y" } } end
	if random:chance(15) then manifest.bin = random:pick({ "init.lua", "missing.lua", "../x.lua", "", "/etc/passwd" }) end
	if random:chance(8) then
		manifest[random:pick({
			"name", "version", "description", "authors", "tags", "bin", "engine", "scripts", "dependencies", "devDependencies", "features", "trusted",
			"android", "ios", "web", random:text(),
		})] = getOddValue(random)
	end
	return manifest
end

---@param random fuzz.Random
---@param dir string
---@param name string
local function writePackage(random, dir, name)
	for _, folder in ipairs({ "src", "tests" }) do fs.mkdirAll(path.join(dir, folder)) end
	const isEncoded, text = pcall(json.encode, getManifest(random, name))
	const manifest = isEncoded and text or "{}"
	if random:chance(97) then fs.write(path.join(dir, "lde.json"), random:chance(4) and random:mutate(manifest) or manifest) end
	if random:chance(95) then fs.write(path.join(dir, "src", "init.lua"), random:pick(SOURCES)) end
	if random:chance(30) then fs.write(path.join(dir, "src", "part.lua"), random:pick(SOURCES)) end
	if random:chance(50) then fs.write(path.join(dir, "tests", "a.test.lua"), random:pick(TESTS)) end
	if random:chance(20) then fs.write(path.join(dir, "build.lua"), random:pick(BUILDS)) end
	if random:chance(6) then fs.write(path.join(dir, name .. "-1.0-1.rockspec"), random:mutate(
		'package = "' .. name .. '"\nversion = "1.0-1"\nsource = { url = "x" }\nbuild = { type = "builtin", modules = { x = "src/init.lua" } }\n')) end
end

--- A directory with a few packages, of which `app` uses the others.
---@param random fuzz.Random
---@param dir string
function project.create(random, dir)
	for _, name in ipairs({ "app", "one", "two", "three" }) do writePackage(random, path.join(dir, name), name) end
end

--- What another program or a crash could have done in the meantime.
---@param random fuzz.Random
---@param dir string
---@return string? what
function project.disturb(random, dir)
	const name = random:pick({
		"lde.lock", "lde.json", "target/.lde-installed", "target/one", "target/one/init.lua", "target", "src/init.lua", ".lde/settings.json", "build.lua",
	})
	const file = path.join(dir, "app", name)
	const kind = random:number(1, 3)
	if kind == 1 then
		if fs.isdir(file) and not fs.islink(file) then fs.rmdir(file) else fs.delete(file) end
		return "removed " .. name
	elseif kind == 2 and fs.isfile(file) then
		fs.write(file, random:mutate(fs.read(file) or ""))
		return "changed " .. name
	elseif not fs.exists(file) then
		fs.mkdirAll(path.dirname(file))
		fs.write(file, random:text())
		return "wrote " .. name
	end
	return nil
end

return project

--- The tests have rocks in directories, and lde gets all of them from luarocks.org. So these are put where lde keeps what
--- it has downloaded from there, together with a list which has no others.
const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")
const process = require("process")

const Tree = require("luarocks-suite.tree")

const BASE = "https://luarocks.org/"

const server = {}

---@alias suite.Versions table<string, { arch: string }[]>

---@return string
local function getHome() return assert(env.var("LDE_SUITE_HOME")) end

---@param url string
---@param pattern string # What stays.
---@return string
local function toName(url, pattern) return (url:gsub("[^" .. pattern .. "]", "_")) end

---@param file string
---@return string? name
---@return string? version
---@return string? arch
local function splitName(file)
	local rest, arch = file:match("^(.+)%.([^.]+)%.rock$")
	if not rest then rest, arch = file:match("^(.+)%.(rockspec)$"), "rockspec" end
	if not rest then return nil end
	const name, version = rest:match("^(.+)%-([^-]+%-%d+)$")
	return name, version, arch
end

--- Every rock in the directories is one of luarocks.org for lde from now on, and nothing else is.
---@param places string[] # Directories, or single rocks and rockspecs.
function server.offer(places)
	const home = getHome()
	-- What it remembers is about the rocks of the last test.
	for _, name in ipairs({ "luarocks-url-cache-5.1.json", "luarocks-names-5.1.json", "rockspecs", "sources", "archives" }) do
		const file = path.join(home, name)
		if fs.isdir(file) then fs.rmdir(file) else fs.delete(file) end
	end
	fs.mkdirAll(path.join(home, "rockspecs"))
	fs.mkdirAll(path.join(home, "archives"))

	const repository = {} ---@type table<string, suite.Versions>
	---@param file string
	local function add(file)
		const base = path.basename(file)
		const name, version, arch = splitName(base)
		if not name or not version or not arch then return end
		const versions = repository[name] or {} ---@type suite.Versions
		repository[name] = versions
		const entries = versions[version] or {} ---@type { arch: string }[]
		versions[version] = entries
		entries[#entries + 1] = { arch = arch }
		const target = arch == "rockspec" and path.join("rockspecs", toName(BASE .. base, "%w"))
			or path.join("archives", toName(BASE .. base, "%w_%-") .. ".archive")
		assert(fs.copy(file, path.join(home, target)))
		if arch ~= "rockspec" and arch ~= "src" then
			-- On luarocks.org each of them has its rockspec beside it.
			entries[#entries + 1] = { arch = "rockspec" }
			const spec = name .. "-" .. version .. ".rockspec"
			const isWindows = jit.os == "Windows"
			const _, text = process.exec(isWindows and "tar" or "unzip", isWindows and { "-xOf", file, spec } or { "-p", file, spec })
			assert(fs.write(path.join(home, "rockspecs", toName(BASE .. spec, "%w")), text or ""))
		end
	end
	for _, place in ipairs(places) do
		if fs.isdir(place) then
			-- The list has only those for Lua 5.1, as the one of luarocks.org.
			const text = fs.read(path.join(place, "manifest-5.1")) or fs.read(path.join(place, "manifest")) or "" ---@type string
			const list = Tree.evaluate(text) --[[@as { repository: table<string, suite.Versions>? }]]
			for name, versions in pairs(list.repository or {}) do
				for version, entries in pairs(versions) do
					for _, entry in ipairs(entries) do
						add(path.join(place, name .. "-" .. version .. "." .. entry.arch .. (entry.arch == "rockspec" and "" or ".rock")))
					end
				end
			end
		else
			add(place)
		end
	end

	const lines = { "commands = {}", "modules = {}", "repository = {" }
	for name, versions in pairs(repository) do
		lines[#lines + 1] = ("   [%q] = {"):format(name)
		for version, entries in pairs(versions) do
			const arches = {} ---@type string[]
			for index, entry in ipairs(entries) do arches[index] = ("{ arch = %q }"):format(entry.arch) end
			lines[#lines + 1] = ("      [%q] = { %s },"):format(version, table.concat(arches, ", "))
		end
		lines[#lines + 1] = "   },"
	end
	lines[#lines + 1] = "}\n"
	assert(fs.write(path.join(home, "luarocks-manifest.raw"), table.concat(lines, "\n")))
	assert(fs.write(path.join(home, "luarocks-manifest.json"), json.encode({ checkedAt = os.time() })))
end

server.splitName = splitName

return server

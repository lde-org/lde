--- Makes `require("lde-build")` work in the state of a build script.

const guest = {}

---@interface lde.build.GuestState
---@field load fun(self: lde.build.GuestState, code: string, name: string?): { call: fun(self: unknown, ...: unknown) }

--- Runs in the state of the build script, so it can use nothing from here. Only strings and functions get there:
--- lists are joined by newlines.
---@param outDir string
---@param cacheDir string
---@param gccBin string
---@param target string
---@param features string
---@param about fun(field: string): string? # What lde.json says.
---@param names string # Of the functions that follow.
---@param ... fun(...: unknown): ...
local function setup(outDir, cacheDir, gccBin, target, features, about, names, ...)
	const build = { outDir = outDir, cacheDir = cacheDir, gccBin = gccBin, target = target }
	const manifest = { ---@type table<string, string | string[] | nil>
		name = about("name"), version = about("version"), description = about("description"), license = about("license"),
	}
	const authors = {} ---@type string[]
	for author in (about("authors") or ""):gmatch("[^\n]+") do authors[#authors + 1] = author end
	manifest.authors = authors
	build.manifest = manifest
	const isEnabled = {} ---@type table<string, boolean>
	for feature in features:gmatch("[^\n]+") do isEnabled[feature] = true end
	build.features = isEnabled

	const methods = { ... }
	local index = 0
	for name in names:gmatch("[^\n]+") do
		index += 1
		const method = methods[index]
		build[name] = function(_, ...) return method(...) end
	end

	const scan = build.scan --[[@as fun(self: unknown, rel: string, glob: string?): string]]
	const cc = build.cc --[[@as fun(self: unknown, ...: string): string, string]]
	---@param rel string
	---@param glob string?
	function build:scan(rel, glob)
		const files = {} ---@type string[]
		for file in scan(self, rel, glob):gmatch("[^\n]+") do files[#files + 1] = file end
		return files
	end
	---@param args string[]
	function build:cc(args) return cc(self, unpack(args)) end

	package.preload["lde-build"] = || -> build
	package.preload["lpm-build"] = || -> build
end

---@param state lde.build.GuestState
---@param build lde.build.Instance
function guest.install(state, build)
	const features = {} ---@type string[]
	for feature in pairs(build.features) do features[#features + 1] = feature end
	const names = { "feature", "dependency", "fetch", "write", "read", "extract", "copy", "delete", "move", "exists",
		"scan", "sh", "cc" }

	const manifest = build.manifest
	const about = { ---@type table<string, string?>
		name = manifest.name, version = manifest.version, description = manifest.description, license = manifest.license,
		authors = table.concat(manifest.authors, "\n"),
	}

	state:load(string.dump(setup), "@lde-build"):call(
		build.outDir, build.cacheDir, build.gccBin, build.target, table.concat(features, "\n"),
		---@param field string
		---@return string?
		field -> about[field],
		table.concat(names, "\n"),
		---@param name string
		name -> build:feature(name),
		---@param alias string
		alias -> build:dependency(alias),
		---@param url string
		url -> build:fetch(url),
		---@param rel string
		---@param content string
		|rel, content| -> build:write(rel, content),
		---@param rel string
		rel -> build:read(rel),
		---@param rel string
		---@param dest string
		|rel, dest| -> build:extract(rel, dest),
		---@param rel string
		---@param dest string
		|rel, dest| -> build:copy(rel, dest),
		---@param rel string
		rel -> build:delete(rel),
		---@param rel string
		---@param dest string
		|rel, dest| -> build:move(rel, dest),
		---@param rel string
		rel -> build:exists(rel),
		---@param rel string
		---@param glob string?
		|rel, glob| -> table.concat(build:scan(rel, glob), "\n"),
		---@param command string
		command -> build:sh(command),
		---@param ... string
		function(...) return build:cc({ ... }) end
	)
end

return guest

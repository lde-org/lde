const console = require("lde-core.base.console")
const edit = require("lde-core.package.edit")
const errors = require("lde-core.base.error")
const findPackage = require("lde-core.package.find")
const gitUrl = require("lde-core.fetch.git-url")
const parseName = require("lde.util.package-name")
const project = require("lde.util.project")
const getSource = require("lde.commands.add.sources")

---@class lde.add.Options
---@field isDevelopment boolean
---@field git string?
---@field path string?
---@field version string?
---@field branch string?
---@field commit string?

---@param text string
---@param options lde.add.Options
---@return lde.add.Request
local function toRequest(text, options)
	const request = { name = text, version = options.version, branch = options.branch, commit = options.commit } ---@type lde.add.Request
	if options.git or options.path then
		request.kind = options.git and "git" or "path"
		request.place = options.git or options.path
		request.name = text:match("^([^@]+)@.+$") or text
		return request
	end

	const wanted, err = parseName(text)
	if not wanted then errors.raise(err) end ---@cast wanted -nil
	if wanted.url then
		request.kind, request.place = "git", wanted.url
		request.name = wanted.name or gitUrl.repoNameFromUrl(wanted.url)
	else
		-- For a name alone, the entry that is there may know better.
		request.kind = wanted.kind == "rock" and "rock" or nil
		request.name = assert(wanted.name)
		request.version = options.version or wanted.version
	end
	return request
end

--- Where the package is from if the user did not say: from where it is now.
---@param request lde.add.Request
---@param existing lde.Dependency?
---@return lde.add.Kind
local function kindOf(request, existing)
	if request.kind then return request.kind end
	const other = existing?.git and "git" or existing?.path and "path"
	if other then
		errors.raise(("Cannot set a version on '%s': it is a %s dependency"):format(request.name, other), {
			hint = ("Use `lde add %s --%s <value>` to change its source."):format(request.name, other),
		})
	end
	return existing?.luarocks and "rock" or "registry"
end

--- The features which a package wants to have on by default. They are written to lde.json, as nothing else turns
--- them on. What is wrong with its manifest is a matter for the next install.
---@param dir string?
---@param name string
---@return string[]?
local function defaultFeatures(dir, name)
	const pkg = dir and findPackage(dir, name)
	if not pkg then return nil end
	const isValid, _, defaults = pcall(|| -> require("lde-core.package.features.parse")(pkg:readConfig().features, name))
	return isValid and defaults or nil
end

---@param text string
---@param options lde.add.Options
local function add(text, options)
	const request = toRequest(text, options)
	const pkg, name = project.open(), request.name
	const list = options.isDevelopment and "devDependencies" or "dependencies" ---@type lde.edit.List
	const config = pkg:readConfig()
	const entries = list == "devDependencies" and config.devDependencies or list == "dependencies" and config.dependencies or {}
	const existing = entries[name]
	if existing and not request.version and not request.place then
		return console.warning("'" .. name .. "' is a dependency already")
	end

	const found = getSource(kindOf(request, existing))(request, pkg)
	const entry = found.entry
	entry.features = existing?.features or defaultFeatures(found.dir, name)
	edit.setDependency(pkg, list, name, entry, found.pin)

	const facts = {} ---@type string[]
	facts[1] = entry.git or entry.path or entry.luarocks and "luarocks" or nil
	if options.isDevelopment then facts[#facts + 1] = "dev" end
	const report = existing and console.changed or console.added
	report(name .. (entry.version and " " .. entry.version or ""), #facts > 0 and table.concat(facts, "  ") or nil)
end

---@param args clap.Args
local function run(args)
	const options = {
		isDevelopment = args:flag("dev"),
		git = args:option("git"),
		path = args:option("path"),
		version = args:option("version"),
		branch = args:option("branch"),
		commit = args:option("commit"),
	} ---@type lde.add.Options
	const names = args:drain()
	if #names == 0 then
		errors.raise("Usage: lde add <name>[@<version>]... | <name> --path <path> | <name> --git <url>")
	end
	if #names > 1 and (options.git or options.path or options.version) then
		errors.raise("--git, --path and --version are for one package, but there are " .. #names .. " names: "
			.. table.concat(names, ", "))
	end
	for _, name in ipairs(names) do add(name, options) end
end

---@type lde.Command
return {
	name = "add",
	usage = "lde add <name>[@<version>]... [--git <url> | --path <dir>]",
	summary = "Add a package: json, rocks:lpeg, gh:owner/repo",
	description = "Add a dependency to lde.json. Always use this instead of editing the manifest by hand, so the lockfile stays in sync.",
	arguments = "<name>  Dependency key; rocks:<name> adds a luarocks dep, and a git shorthand (gh:owner/repo or gh:<pkg>@owner/repo) adds a git dep",
	options = {
		{ name = "--dev", text = "Add to devDependencies" },
		{ name = "--git", value = "url", text = "Add a git dependency (commit auto-pinned)" },
		{ name = "--path", value = "dir", kind = "directory", text = "Add a local path dependency" },
		{ name = "--branch", value = "branch", text = "With --git: use a specific branch" },
		{ name = "--commit", value = "sha", text = "With --git: pin a specific commit" },
		{
			name = "--version", value = "version",
			text = "Registry dependency version or range (defaults to newest, saved as ^<version>)",
		},
	},
	run = run,
}

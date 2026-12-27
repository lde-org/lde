const ansi = require("ansi")
const path = require("path")

const errors = require("lde-core.base.error")
const features = require("lde-core.package.features")
const locate = require("lde-core.install.location")
const findPackage = require("lde-core.package.find")
const packages = require("lde-core.package")
const project = require("lde.util.project")

---@class lde.tree.Dependency
---@field name string
---@field info lde.Dependency

--- What a package needs, sorted. The lockfile of the root says where each one was found.
---@param pkg lde.Package
---@param locked table<string, lde.Dependency>
---@return lde.tree.Dependency[]
local function dependenciesOf(pkg, locked)
	const found = {} ---@type lde.tree.Dependency[]
	for name, info in pairs(pkg:getDependencies()) do
		const pin = locked[name]
		if pin and not info.path then
			const merged = {} ---@type lde.Dependency
			for key, value in pairs(info) do merged[key] = value end
			for key, value in pairs(pin) do merged[key] = value end
			info = merged
		end
		found[#found + 1] = { name = name, info = info }
	end
	table.sort(found, |a, b| -> a.name < b.name)
	return found
end

---@param pkg lde.Package
---@param dependency lde.tree.Dependency
---@return lde.Package?
---@return string? err
local function open(pkg, dependency)
	const dir, err = locate(pkg, dependency.name, dependency.info)
	if not dir then return nil, err end
	const info = dependency.info
	-- Only a repository can have several, of which one is meant. The others may have any name.
	if info.path or info.luarocks then return packages.open(dir, info.rockspec) end
	return findPackage(dir, info.name or dependency.name, info.rockspec)
end

--- Everything on a way from the root to one dependency.
---@param root lde.Package
---@param target string
---@param locked table<string, lde.Dependency>
---@return table<string, true>
local function findWay(root, target, locked)
	const way = {} ---@type table<string, true>
	const isOpen = {} ---@type table<string, true?> # So that circles end.

	---@param pkg lde.Package
	---@return boolean isOnWay
	local function visit(pkg)
		local isOnWay = false
		for _, dependency in ipairs(dependenciesOf(pkg, locked)) do
			const name = dependency.name
			local leadsThere = name == target
			if not isOpen[name] then
				isOpen[name] = true
				const child = open(pkg, dependency)
				if child and visit(child) then leadsThere = true end
				isOpen[name] = nil
			end
			if leadsThere then way[name], isOnWay = true, true end
		end
		return isOnWay
	end

	if not visit(root) then
		errors.raise("'" .. target .. "' is not a dependency of " .. root:getName(), {
			hint = "Run `lde sync` first: transitive dependencies are resolved from the lockfile.",
		})
	end
	way[root:getName()] = true
	return way
end

---@param info lde.Dependency
---@return string
local function describe(info)
	if info.path then return info.path end
	const place = info.luarocks and "luarocks"
		or (info.git or info.archive or ""):gsub("^https?://", ""):gsub("%.git$", "")
	return (info.version and info.version .. "  " or "") .. place
end

---@param root lde.Package
---@param locked table<string, lde.Dependency>
---@param way table<string, true>? # All else is gray.
local function printTree(root, locked, way)
	const isOpen = { [path.normalize(root:getDir())] = true } ---@type table<string, true?>

	---@param name string
	local function styled(name) return way and not way[name] and ansi.colorize("gray", name) or name end

	---@param pkg lde.Package
	---@param prefix string
	local function printChildren(pkg, prefix)
		const enabled = features.enabledDependencies(features.of(pkg), nil)
		const dependencies = dependenciesOf(pkg, locked)
		for index, dependency in ipairs(dependencies) do
			const name, isLast = dependency.name, index == #dependencies
			---@param label string
			---@param detail string
			local function line(label, detail)
				print(prefix .. ansi.colorize("gray", isLast and "└── " or "├── ") .. label .. "  " .. ansi.colorize("gray", detail))
			end

			if dependency.info.optional and not enabled[name] then
				line(name, "optional, not used on " .. jit.os)
				continue
			end
			const child, err = open(pkg, dependency)
			if not child then
				line(ansi.colorize("red", name), err or "not installed, run `lde sync`")
				continue
			end
			const dir = path.normalize(child:getDir())
			if isOpen[dir] then
				line(name, "depends on itself, shown above")
				continue
			end
			line(styled(name), describe(dependency.info))
			isOpen[dir] = true
			printChildren(child, prefix .. (isLast and "    " or "│   "))
			isOpen[dir] = nil
		end
	end

	print(root:getName())
	printChildren(root, "")
end

---@param args clap.Args
local function run(args)
	const target = args:option("why")
	const pkg = project.open()
	const lockfile = pkg:readLockfile()
	const isUsable = lockfile and not lockfile:isStale(pkg:readConfig())
	const locked = isUsable and lockfile?.raw.dependencies or {}
	printTree(pkg, locked, target and target ~= pkg:getName() and findWay(pkg, target, locked) or nil)
end

---@type lde.Command
return {
	name = "tree",
	usage = "lde tree [--why <name>]",
	description = "Show the dependency tree. --why highlights the chain that pulls in <name> and dims the rest.",
	options = {
		{
			name = "--why", value = "name",
			text = "Highlight the dependency chain leading to <name>; everything else is dimmed",
		},
	},
	run = run,
}

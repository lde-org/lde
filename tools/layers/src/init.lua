--- Checks that the code is a hierarchy: `lde -C tools/layers run`.
---
--- Each folder below is a layer. It may use itself and the layers above it in the list, never one below. Files
--- do not use each other in circles either, and stay small enough to read in one go.
const fs = require("fs")
const path = require("path")

--- The lowest layer first.
const LAYERS = {
	["lde-core"] = {
		"base", "home", "sandbox", "fetch", "package", "native", "language", "run", "build", "install", "bundle", "compile",
		"testing", "watch", "scaffold",
	},
	["lde"] = { "util", "github", "testing", "web", "cli", "commands", "init" },
}
const PACKAGES = { "util", "lde-test", "lde-build", "lde-registry", "lde-core", "lde" }
const MAX_LINES = 300

const problems = {} ---@type string[]
const uses = {} ---@type table<string, string[]>
const files = {} ---@type table<string, string>

---@param list string[]
---@param item string?
---@return integer?
local function indexOf(list, item)
	for index, entry in ipairs(list) do
		if entry == item then return index end
	end
	return nil
end

for _, package in ipairs(PACKAGES) do
	const source = path.join("..", "..", "packages", package, "src")
	for file in fs.scan(source, "**/*.lua") do
		const module = file:gsub("\\", "/"):gsub("%.lua$", ""):gsub("/?init$", ""):gsub("/", ".")
		files[module == "" and package or package .. "." .. module] = path.join(source, file)
	end
end

for module, file in pairs(files) do
	const content = assert(fs.read(file))
	const _, lines = content:gsub("\n", "\n")
	if lines > MAX_LINES then
		problems[#problems + 1] = ("%s has %d lines, more than %d"):format(file, lines, MAX_LINES)
	end

	const package, folder = module:match("^([^.]+)%.?([^.]*)")
	const layers = LAYERS[package]
	const own = layers and indexOf(layers, folder == "" and "init" or folder)
	if layers and not own then problems[#problems + 1] = file .. " is in no layer" end

	uses[module] = {}
	for line in content:gmatch("[^\n]+") do
		const used = line:gsub("%-%-.*", ""):match('require%(?%s*"([^"]+)"')
		if used and files[used] then
			table.insert(uses[module], used)
			const usedPackage, usedFolder = used:match("^([^.]+)%.?([^.]*)")
			if usedPackage == package then
				const other = layers and indexOf(layers, usedFolder == "" and "init" or usedFolder)
				if own and other and other > own then
					problems[#problems + 1] = ("%s is below %s, but uses it"):format(module, used)
				end
			elseif assert(indexOf(PACKAGES, usedPackage)) > assert(indexOf(PACKAGES, package)) then
				problems[#problems + 1] = ("%s is below %s, but uses it"):format(module, used)
			end
		end
	end
end

const state = {} ---@type table<string, "open" | "done">
---@param module string
---@param chain string[]
local function visit(module, chain)
	chain[#chain + 1] = module
	if state[module] == "open" then
		problems[#problems + 1] = "a circle: " .. table.concat(chain, " > ", assert(indexOf(chain, module)))
	elseif not state[module] then
		state[module] = "open"
		for _, used in ipairs(uses[module] or {}) do visit(used, chain) end
		state[module] = "done"
	end
	chain[#chain] = nil
end
for module in pairs(files) do visit(module, {}) end

table.sort(problems)
for _, problem in ipairs(problems) do print(problem) end
print(#problems == 0 and "The layers are fine" or #problems .. " problems")
os.exit(#problems == 0 and 0 or 1)

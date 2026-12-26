--- Makes directories with files for tests.
const env = require("env")
const fs = require("fs")
const json = require("lde-core.base.json")
const path = require("path")

const project = {}

--- Writes files below a new directory of the temporary one. A table becomes JSON.
---@param name string # Of the directory.
---@param files table<string, string | {}>
---@return string dir
function project.write(name, files)
	const dir = path.join(env.tmpdir(), name)
	for file, content in pairs(files) do
		const target = path.join(dir, file)
		fs.mkdirAll(path.dirname(target))
		assert(fs.write(target, type(content) == "string" and content or json.encode(content)))
	end
	return dir
end

--- A package with an lde.json, and a src/init.lua if `files` has none.
---@param name string
---@param config {}? # Fields of lde.json besides name and version.
---@param files table<string, string>?
---@return string dir
function project.create(name, config, files)
	const manifest = { name = name, version = "0.1.0" } ---@type table<string, unknown>
	for key, value in pairs(config or {}) do manifest[key] = value end
	const all = { ["lde.json"] = manifest, ["src/init.lua"] = "return '" .. name .. "'" } ---@type table<string, string | {}>
	for file, content in pairs(files or {}) do all[file] = content end
	return project.write(name, all)
end

--- What a JSON file of a package has.
---@param dir string
---@param file string?
---@return table<string, unknown>
function project.read(dir, file) return assert(json.read(path.join(dir, file or "lde.json"))) end

return project

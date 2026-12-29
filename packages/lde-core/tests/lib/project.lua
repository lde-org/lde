--- Makes directories with files for tests.
const fs = require("fs")
const env = require("env")
const path = require("path")
const process = require("process")

const json = require("lde-core.base.json")
const packages = require("lde-core.package")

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

--- Sets when a file was changed. BusyBox and Android only know this way to write a time.
---@param file string
---@param time integer # In seconds.
function project.setTime(file, time)
	assert(process.exec("touch", { "-t", os.date("%Y%m%d%H%M.%S", time) --[[@as string]], file }) == 0, "touch failed")
end

--- A package with an lde.json, and a src/init.lua if `files` has none.
---@param name string
---@param config {}? # Fields of lde.json besides name and version.
---@param files table<string, string>?
---@return lde.Package
---@return string dir
function project.create(name, config, files)
	const manifest = { name = name, version = "0.1.0" } ---@type table<string, unknown>
	for key, value in pairs(config or {}) do manifest[key] = value end
	const all = { ["lde.json"] = manifest, ["src/init.lua"] = "return '" .. name .. "'" } ---@type table<string, string | {}>
	for file, content in pairs(files or {}) do all[file] = content end
	const dir = project.write(name, all)
	return assert(packages.open(dir)), dir
end

return project

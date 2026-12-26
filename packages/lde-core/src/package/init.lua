--- Opens packages.
const fs = require("fs")
const env = require("env")
const util = require("util")

const manifest = require("lde-core.package.manifest")
const Package = require("lde-core.package.package")

-- Most packages have none.
const Rock = util.lazy(|| -> require("lde-core.package.rock"))

const packages = {}

--- Opens the package in a directory, by default in the current one.
---@param dir string?
---@param rockspec string? # File or URL, for a directory without lde.json.
---@return lde.Package?
---@return string? err
function packages.open(dir, rockspec)
	dir = dir or env.cwd()
	-- A shell can be in a directory that was deleted.
	if not dir then return nil, "Current working directory no longer exists (it may have been deleted)" end

	const file = manifest.pathIn(dir)
	if fs.exists(file) then
		const content = fs.read(file)
		if not content then return nil, "Could not read lde.json: " .. file end
		const config, err = manifest.decode(content, file)
		if not config then return nil, err end
		return Package.new(dir)
	end

	if not rockspec and not Rock().findSpec(dir) then return nil, "No package found in directory: " .. dir end
	return packages.openRock(dir, rockspec)
end

---@param dir string
---@param rockspec string? # File or URL. By default the one in the directory.
---@param isSrcRock boolean? # Whether the source came with the rockspec.
---@return lde.Package?
---@return string? err
function packages.openRock(dir, rockspec, isSrcRock)
	const rock, err = Rock().open(dir, rockspec, isSrcRock)
	return rock and Package.new(rock.dir, rock), err
end

return packages

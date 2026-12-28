--- What most commands start with.
const build = require("lde-core.build")
const errors = require("lde-core.base.error")
const install = require("lde-core.install")
const packageAbove = require("lde.util.package-above")
const Package = require("lde-core.package")

const project = {}

--- The package in the current directory. Raises an error if there is none.
---@return lde.Package
function project.open()
	const pkg, err = Package.open()
	if not pkg then errors.raise(err, { hint = packageAbove() }) end ---@cast pkg -nil
	return pkg
end

--- Makes a package ready to run. It is built after its dependencies, as its build script may use them.
---@param pkg lde.Package
function project.prepare(pkg)
	install.dependencies(pkg)
	build.run(pkg)
end

return project

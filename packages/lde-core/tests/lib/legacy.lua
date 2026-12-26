-- Temporary: the old methods of a package, for tests which are not rewritten yet.
const Package = require("lde-core.package.package")
const packages = require("lde-core.package")
const verbosity = require("lde-core.base.verbosity")
const install, build = require("lde-core.install"), require("lde-core.build")
const run = require("lde-core.run.package")
const P = Package --[[@as any]]
P.installDependencies = install.dependencies
P.installDevDependencies = install.devDependencies
P.updateDependencies = require("lde-core.install.update")
P.build = build.run
P.bundle = require("lde-core.bundle")
P.compile = require("lde-core.compile")
P.bloat = require("lde-core.bundle.bloat")
P.runTests = require("lde-core.testing")
P.runBuildScript = require("lde-core.build.script")
P.runScript = require("lde-core.run.script").run
P.runFile = function(self, ...) build.run(self) return run.file(self, ...) end
P.runFilePrepared = run.file
P.runString = function(self, ...) build.run(self) return run.string(self, ...) end
P.createState = function(self, ...) build.run(self) install.dependencies(self) return run.createState(self, ...) end
P.getDependencyPath = function(self, ...) return require("lde-core.install.location")(self, ...) end
P.open, P.openLDE, P.openRockspec = packages.open, packages.open, packages.openRock
P.init = require("lde-core.scaffold")
P.Config = require("lde-core.package.config")
const native = require("lde-core.build.rock.native")
P.nativeGccArgs, P.resolveExternalDeps = native.gccArgs, require("lde-core.build.rock.external").resolve
return setmetatable({
	Package = Package, Lockfile = require("lde-core.package.lockfile"), runtime = require("lde-core.run.runtime"),
	error = require("lde-core.base.error"),
}, { __index = verbosity, __newindex = verbosity })

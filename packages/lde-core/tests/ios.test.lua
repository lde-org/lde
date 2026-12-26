const test = require("lde-test")

const lde = require("tests.lib.legacy")
const toolchain = require("lde-core.native.toolchain")
const sea = require("sea")
const staticlib = require("lde-core.native.static-library")

const fs = require("fs")
const env = require("env")
local path = require("path")

local tmpBase = path.join(env.tmpdir(), "lde-ios-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

test.it("staticlib: an iOS artifact with no recoverable objects fails the build naming the package", function()
	local pkgDir = path.join(tmpBase, "static-only-pkg")
	fs.mkdirAll(path.join(pkgDir, "target", "static-only-pkg"))
	local artifact = path.join(pkgDir, "target", "static-only-pkg", "prebuilt.so")
	fs.write(artifact, "not a real shared library")
	local pkg = {
		getName = function() return "static-only-pkg" end,
		getModulesDir = function() return path.join(pkgDir, "target") end,
	}

	local previousTarget = toolchain.getTarget()
	toolchain.setTarget(assert(sea.getTarget("ios-aarch64-app")))
	local ok, err = pcall(staticlib.collect, pkg, {
		{ name = "prebuilt", path = artifact, ext = "so", cpath = "prebuilt.so" },
	})
	toolchain.setTarget(previousTarget)

	test.falsy(ok, "iOS must reject an artifact that cannot be statically linked")
	local message = tostring(err)
	test.includes(message, "static-only-pkg", message)
	test.includes(message, "prebuilt", message)
	test.includes(message, "ios-aarch64-app", message)
	test.includes(message, "forbids loading code", message)
end)

test.it("staticlib: non-iOS targets still fall back to extract-and-load", function()
	local pkgDir = path.join(tmpBase, "fallback-pkg")
	fs.mkdirAll(path.join(pkgDir, "target", "fallback-pkg"))
	local artifact = path.join(pkgDir, "target", "fallback-pkg", "prebuilt.so")
	fs.write(artifact, "not a real shared library")
	local pkg = {
		getName = function() return "fallback-pkg" end,
		getModulesDir = function() return path.join(pkgDir, "target") end,
	}

	local previousTarget = toolchain.getTarget()
	toolchain.setTarget(assert(sea.getTarget("macos-x86-64")))
	local ok, collected = pcall(staticlib.collect, pkg, {
		{ name = "prebuilt", path = artifact, ext = "so", cpath = "prebuilt.so" },
	})
	toolchain.setTarget(previousTarget)

	test.truthy(ok, tostring(collected))
	test.equal(#collected.fellBack, 1, "the fallback is reported, not raised")
	local firstFallback = collected.fellBack[1]
	test.truthy(firstFallback, "a fallback entry must be present")
	test.equal(firstFallback and firstFallback.name, "prebuilt")
end)

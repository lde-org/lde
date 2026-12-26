const test = require("lde-test")

const lde = require("lde-core")
const toolchain = require("lde-core.global.toolchain")
const sea = require("sea")
const ios = require("sea.ios")
const staticlib = require("lde-core.package.staticlib")

const fs = require("fs")
const env = require("env")
local path = require("path")

local tmpBase = path.join(env.tmpdir(), "lde-ios-tests")
fs.rmdir(tmpBase)
fs.mkdir(tmpBase)

-- ── Info.plist generation ───────────────────────────────────────────────────

test.it("ios plist: encodes dictionaries, arrays, scalars and escapes XML", function()
	local xml = ios.encodePlist({
		Alpha = "a & b < c > d \" e ' f",
		["Weird<Key>"] = true,
		Count = 3,
		Ratio = 0.5,
		List = { "x", "y", 2 },
		Empty = {},
	})
	test.includes(xml, "<string>a &amp; b &lt; c &gt; d &quot; e &apos; f</string>", xml)
	test.includes(xml, "<key>Weird&lt;Key&gt;</key>", xml)
	test.includes(xml, "<true/>", xml)
	test.includes(xml, "<integer>3</integer>", xml)
	test.includes(xml, "<real>0.5</real>", xml)
	test.includes(xml, "<array>", xml)
	test.includes(xml, "<string>x</string>", xml)
	test.includes(xml, "<integer>2</integer>", xml)
	test.includes(xml, "<key>Empty</key>\n\t<dict/>", xml)
	test.includes(xml, "<plist version=\"1.0\">", xml)
	test.includes(xml, "</plist>", xml)
end)

test.it("ios plist: mergePlist deep-merges dictionaries and replaces arrays/scalars", function()
	local base = {
		Keep = "yes",
		Nested = { A = 1, B = { C = 2 } },
		List = { 1, 2 },
		Flag = false,
	}
	local extra = {
		Flag = true,
		Nested = { B = { D = 3 }, E = 4 },
		List = { 9 },
		New = "added",
	}
	local merged = ios.mergePlist(base, extra)
	test.equal(merged.Keep, "yes")
	test.equal(merged.Flag, true)
	test.equal(merged.Nested.A, 1)
	test.equal(merged.Nested.B.C, 2)
	test.equal(merged.Nested.B.D, 3)
	test.equal(merged.Nested.E, 4)
	test.equal(#merged.List, 1)
	test.equal(merged.List[1], 9)
	test.equal(merged.New, "added")
	-- inputs untouched
	test.equal(base.Flag, false)
	test.equal(base.Nested.B.D, nil)
	test.equal(#base.List, 2)
end)

test.it("ios plist: device Info.plist reflects the contract", function()
	local info = ios.buildInfoPlist({
		executable = "myapp",
		bundleId = "dev.example.myapp",
		displayName = "My App",
		version = "1.2.3",
		build = "7",
		sdk = "iphoneos",
		extra = {
			UIFileSharingEnabled = true,
			LSSupportsOpeningDocumentsInPlace = true,
			UIApplicationSceneManifest = { UIApplicationSupportsMultipleScenes = true },
		},
	})
	test.equal(info.CFBundleIdentifier, "dev.example.myapp")
	test.equal(info.CFBundleDisplayName, "My App")
	test.equal(info.CFBundleName, "My App")
	test.equal(info.CFBundleExecutable, "myapp")
	test.equal(info.CFBundlePackageType, "APPL")
	test.equal(info.CFBundleShortVersionString, "1.2.3")
	test.equal(info.CFBundleVersion, "7")
	test.equal(info.MinimumOSVersion, "15.0")
	test.equal(info.CFBundleSupportedPlatforms[1], "iPhoneOS")
	test.equal(info.UIDeviceFamily[1], 1)
	test.equal(info.UIDeviceFamily[2], 2)
	test.equal(info.LSRequiresIPhoneOS, true)
	test.equal(info.UIRequiredDeviceCapabilities[1], "arm64")
	-- merged-last extras: booleans added, nested dictionaries merged
	test.equal(info.UIFileSharingEnabled, true)
	test.equal(info.LSSupportsOpeningDocumentsInPlace, true)
	test.equal(info.UIApplicationSceneManifest.UIApplicationSupportsMultipleScenes, true)
	local configurations = info.UIApplicationSceneManifest.UISceneConfigurations.UIWindowSceneSessionRoleApplication
	test.equal(configurations[1].UISceneDelegateClassName, "LdeSceneDelegate")
	local xml = ios.encodePlist(info)
	test.includes(xml, "<key>UILaunchScreen</key>\n\t<dict/>", xml)
end)

test.it("ios plist: simulator Info.plist has no arm64 device requirement", function()
	local info = ios.buildInfoPlist({
		executable = "myapp",
		bundleId = "dev.example.myapp",
		displayName = "My App",
		sdk = "iphonesimulator",
	})
	test.equal(info.CFBundleSupportedPlatforms[1], "iPhoneSimulator")
	test.equal(info.UIRequiredDeviceCapabilities, nil)
	test.equal(info.CFBundleShortVersionString, "0.1.0")
	test.equal(info.CFBundleVersion, "1")
end)

test.it("ios plist: an icon adds the AppIcon keys", function()
	local info = ios.buildInfoPlist({
		executable = "myapp",
		bundleId = "dev.example.myapp",
		displayName = "My App",
		sdk = "iphonesimulator",
		hasIcon = true,
	})
	test.equal(info.CFBundleIconFiles[1], "AppIcon")
	test.equal(info.CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconFiles[1], "AppIcon")
end)

-- ── static-only native libraries ────────────────────────────────────────────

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

const path = require("path")
const fs = require("fs")
const sea = require("sea")

const install = require("lde-core.install")
const build = require("lde-core.build")
const builder = require("lde-core.native.builder")
const bundlePackage = require("lde-core.bundle")
const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const exportScanner = require("lde-core.bundle.exports")
const features = require("lde-core.package.features")
const nativeext = require("lde-core.native.extensions")
const staticlib = require("lde-core.native.static-library")
const timings = require("lde-core.base.timings")
const toolchain = require("lde-core.native.toolchain")

--- One run of `lde compile`.
---@class lde.compile.Job
---@field package lde.Package
---@field target sea.Target? # nil for a native build
---@field config lde.Package.Config
---@field exports sea.Export[] # of a shared library, once it is bundled
---@field isServed boolean # a web app for `lde run`

---@alias lde.compile.Modules { name: string, modules: { name: string, code: string, aliases: string[]? }[] }

--- The Lua half of a program: one chunk, or its modules.
---@class lde.compile.Bundle
---@field name string # the main module
---@field source string?
---@field modules { name: string, code: string, aliases: string[]? }[]?

--- The native half.
---@class lde.compile.Native
---@field link sea.NativeCode
---@field libraries sea.Library[] # what cannot be linked

--- What can be made of a package. Every kind goes through the same steps, see `produce`.
---@class lde.compile.Kind
---@field label string # for `--timings`
---@field bundle fun(job: lde.compile.Job): lde.compile.Bundle
---@field fallback string? # what happens to a native library that cannot be linked; nil where that is an error, or linking is not tried
---@field isLinkingNative boolean
---@field compile fun(job: lde.compile.Job, bundle: lde.compile.Bundle, native: lde.compile.Native): string?, string?

--- One Lua chunk. Native libraries are not in it: they are linked into the app, or shipped beside it.
---@param job lde.compile.Job
---@return lde.compile.Bundle
local function bundleChunk(job)
	return { name = job.package:getName(), source = bundlePackage(job.package, { native = false }) --[[@as string]] }
end

--- The modules one by one, so that a program only loads those which it uses.
---@param job lde.compile.Job
---@param raw true | "source" # bytecode or source
---@param transform (fun(content: string, chunkName: string): string)?
---@return lde.compile.Bundle
local function bundleModules(job, raw, transform)
	const bundle = bundlePackage(job.package, { raw = raw, transform = transform }) --[[@as lde.compile.Modules]]
	-- Packages named "tests" skip the entry dir via the test-fixture filter, hence the name comparison in bundlePackage.
	for _, module in ipairs(bundle.modules) do
		if module.name == bundle.name then return bundle end
	end
	const bin = job.config.bin
	errors.raise("Cannot compile: no entry module '" .. bundle.name .. "' in the bundle (is "
		.. (bin and ("src/" .. bin) or "src/init.lua") .. " present?)")
end

--- Collects the `---@export` functions of every module, and makes them register themselves.
---@param exports sea.Export[]
---@return fun(content: string, chunkName: string): string
local function exportTransform(exports)
	---@type table<string, string>
	const origins = {}
	return function(content, chunkName)
		-- The Teal build keeps each .tl next to the .lua it generated; its annotations live only there.
		const tealPath = chunkName:gsub("%.lua$", ".tl")
		const tealSource = tealPath ~= chunkName and fs.read(tealPath)
		if tealSource then
			const transplanted, err = exportScanner.transplant(content, tealSource, tealPath)
			if not transplanted then errors.raise(err) end ---@cast transplanted -nil
			content, chunkName = transplanted, tealPath
		end

		const rewritten, found, err = exportScanner.process(content, chunkName)
		if not rewritten or not found then errors.raise(err) end ---@cast rewritten -nil
		---@cast found -nil
		for _, export in ipairs(found) do
			if origins[export.name] then
				errors.raise("export '" .. export.name .. "' is declared twice: in " .. origins[export.name] .. " and " .. chunkName)
			end
			origins[export.name] = chunkName
			exports[#exports + 1] = export
		end
		return rewritten
	end
end

---@type lde.compile.Kind
const executable = {
	label = "sea compile",
	bundle = |job| -> bundleModules(job, true),
	fallback = "it is embedded and extracted at runtime",
	isLinkingNative = true,
	compile = function(job, bundle, native)
		return builder.get():compile({
			name = bundle.name,
			modules = bundle.modules,
			libraries = native.libraries,
			link = native.link,
			target = job.target?.name,
			compiler = toolchain.getCCBin(),
		})
	end,
}

---@type lde.compile.Kind
const shared = {
	label = "sea compile",
	bundle = function(job)
		const bundle = bundleModules(job, true, exportTransform(job.exports))
		if #job.exports == 0 then
			errors.raise('Cannot compile a shared library: no `---@export "C"` annotations found in ' .. job.package:getName())
		end
		return bundle
	end,
	-- A shared library exports a C ABI to its host; its native modules are extracted and loaded, as their lua_* must
	-- resolve to this library's own LuaJIT, which the POSIX link does per image.
	isLinkingNative = false,
	compile = function(job, bundle, native)
		return builder.get():compileShared({
			name = bundle.name,
			modules = bundle.modules,
			libraries = native.libraries,
			exports = job.exports,
			target = job.target?.name,
			compiler = toolchain.getCCBin(),
		})
	end,
}

--- A path in lde.json is relative to the package.
---@param job lde.compile.Job
---@param file string?
---@return string?
local function resolve(job, file)
	return file and path.join(job.package:getDir(), file) or nil
end

---@type lde.compile.Kind
const android = {
	label = "android apk",
	bundle = bundleChunk,
	fallback = "it is shipped in the APK and loaded at runtime",
	isLinkingNative = true,
	compile = function(job, bundle, native)
		const name, config = job.package:getName(), job.config.android or {}
		---@type string[]
		const extraLibraries = {}
		for _, library in ipairs(config.libs or {}) do extraLibraries[#extraLibraries + 1] = assert(resolve(job, library)) end
		return builder.get():compileAndroid({
			name = name,
			source = assert(bundle.source),
			target = assert(job.target).name,
			packageName = config.package or ("dev.lde." .. name:gsub("[^%w_]", "_"):lower()),
			label = config.label,
			versionName = job.config.version,
			versionCode = config.versionCode,
			permissions = config.permissions,
			icon = resolve(job, config.icon),
			fullscreen = config.fullscreen,
			extraLibraries = extraLibraries,
			dex = resolve(job, config.dex),
			services = config.services,
			providers = config.providers,
			libraries = native.libraries,
			link = native.link,
		})
	end,
}

---@type lde.compile.Kind
const ios = {
	label = "ios app",
	bundle = bundleChunk,
	isLinkingNative = true,
	compile = function(job, bundle, native)
		const config = job.config.ios or {}
		return builder.get():compileIos({
			name = bundle.name,
			source = bundle.source,
			target = assert(job.target).name,
			compiler = toolchain.getCCBin(),
			bundleId = config.bundleId or "",
			displayName = config.displayName,
			version = config.version or job.config.version,
			build = config.build,
			icon = resolve(job, config.icon),
			plist = config.plist,
			link = native.link,
		})
	end,
}

--- Natively this is an error of the loader, with the name in it. On the web the module would just not be there.
---@param artifacts sea.Artifact[]
local function warnAboutOpeners(artifacts)
	for _, artifact in ipairs(artifacts) do
		for _, symbol in ipairs(artifact.module and {} or artifact.symbols) do
			if symbol.name:match("^luaopen_") then
				console.warning(("'%s' has the function %s, but require(\"%s\") needs it to be named luaopen_%s"):format(
					path.basename(assert(artifact.path)), symbol.name, artifact.name, (artifact.name:gsub("[%.-]", "_"))))
			end
		end
	end
end

---@type lde.compile.Kind
const web = {
	label = "web app",
	bundle = function(job)
		const bundle = bundleModules(job, "source")
		for _, module in ipairs(bundle.modules or {}) do
			if module.name == "web" or module.name == "webgpu" then
				console.warning(("The module '%s' of this app is not used: require(\"%s\") is the one of the web host"):format(
					module.name, module.name))
			end
		end
		return bundle
	end,
	isLinkingNative = true,
	compile = function(job, bundle, native)
		const config = job.config.web or {}
		warnAboutOpeners(native.link.artifacts)
		---@type string?
		local compiler
		if #native.link.objects > 0 then
			require("lde-core.native.wasmcc").ensure()
			compiler = toolchain.getCCBin()
		end
		const dir, title = job.package:getDir(), config.title or job.package:getName()
		const app, err = builder.get():compileWeb({
			name = bundle.name,
			modules = assert(bundle.modules),
			title = title,
			dir = dir,
			files = config.files,
			link = native.link,
			compiler = compiler,
		})
		if not app then return nil, err end ---@cast app -nil
		require("lde-core.compile.web-page").write(app,
			{ dir = dir, title = title, description = job.config.description }, config, { isServed = job.isServed })
		return app
	end,
}

---@param target sea.Target?
---@param isShared boolean
---@return lde.compile.Kind
local function chooseKind(target, isShared)
	const made = target?.kind
	if made == "apk" or made == "aab" then return android end
	if made == "app" then return ios end
	if made == "web" then return web end
	return isShared and shared or executable
end

---@param job lde.compile.Job
---@return lde.nativeext.File[]
local function findNativeFiles(job)
	const files = nativeext.scan(job.package:getModulesDir(), {
		-- Cross-compiling selects the target's suffixes; a native build selects the host's.
		exts = nativeext.extsFor(job.target and job.target.platform or nativeext.hostPlatform()),
		rootName = job.package:getName(),
		-- Same feature globs as the Lua half, so a feature can drop a native backend as well as the Lua driving it.
		excludesFor = features.resolverFor(job.package),
	})
	if job.target?.kind ~= "web" then return files end

	---@type lde.nativeext.File[]
	const usable = {}
	for _, file in ipairs(files) do
		const handle = io.open(file.path, "rb")
		const isWasm = handle ~= nil and sea.isWasm(handle:read(4) or "")
		if handle then handle:close() end
		if isWasm then
			usable[#usable + 1] = file
		else
			-- A prebuilt library, or one left by a dependency which is gone. An app may do without it.
			console.warning("Native library '" .. file.name .. "' was not built for the web and is left out")
		end
	end
	return usable
end

---@param job lde.compile.Job
---@param kind lde.compile.Kind
---@return lde.compile.Native
local function collectNative(job, kind)
	const files = findNativeFiles(job)
	if not kind.isLinkingNative then
		return { link = { objects = {}, libs = {}, artifacts = {} }, libraries = files }
	end
	-- Linked into the program, native code needs no temporary file and no dlopen.
	const collected = staticlib.collect(job.package, files)
	for _, fallback in ipairs(collected.fellBack) do
		console.warning(("Native library '%s' cannot be statically linked (%s); %s"):format(
			fallback.name, fallback.reason, assert(kind.fallback)))
	end
	return { link = collected, libraries = collected.shared }
end

---@generic T
---@param label string
---@param category string
---@param step fun(): T
---@return T
local function timed(label, category, step)
	if not timings.active() then return step() end
	const handle = timings.start(label, category)
	const result, err = step()
	timings.finish(handle)
	return result, err
end

---@param package lde.Package
---@param target sea.Target?
---@param opts { shared: boolean?, isServed: boolean? }
---@return string file
local function produce(package, target, opts)
	-- Before the dependencies are built, which takes long.
	if target then
		const canBuild, err = builder.get():checkTarget(target)
		if not canBuild then errors.raise(err) end
	end
	const kind = chooseKind(target, opts.shared == true)
	const name = package:getName()

	-- The package builds after its dependencies: a build script may run them.
	install.dependencies(package)
	timed("build " .. name, "build", || -> build.run(package))

	---@type lde.compile.Job
	const job = {
		package = package,
		target = target,
		config = package:readConfig(),
		exports = {},
		isServed = opts.isServed == true,
	}
	const bundle = timed("bundle " .. name, "bundle", || -> kind.bundle(job))
	const native = collectNative(job, kind)
	const file, err = timed(kind.label, "compile", || -> kind.compile(job, bundle, native))
	if not file then errors.raise(err, { hint = err and builder.getHint(err) }) end ---@cast file -nil
	return file
end

---@param package lde.Package
---@param targetName? string # release target to cross-compile for (e.g. "windows-x86-64"); nil = native
---@param opts? { shared: boolean?, isServed: boolean? } # shared: link a shared library exporting the package's `---@export` functions; isServed: a web app for `lde run`
---@return string file
local function compilePackage(package, targetName, opts)
	-- Resolved up front so a typo'd --target fails before any build/install work.
	---@type sea.Target?
	local target
	if targetName then
		const found, err = sea.getTarget(targetName)
		if not found then errors.raise(err) end ---@cast found -nil
		-- A target matching the host is a native build.
		if not builder.get():isHostTarget(found) then target = found end
	end

	-- The whole pipeline (build.lua, rockspec native modules) reads the current target so native dependencies are
	-- built for the target, not the host.
	toolchain.setTarget(target)
	features.setTarget(target)
	const ok, result = pcall(produce, package, target, opts or {})
	toolchain.setTarget(nil)
	features.setTarget(nil)

	if not ok then
		if errors.isKnown(result) then error(result, 0) end
		-- pcall prefixes the error with its chunk position; strip it like the test framework does.
		const message = tostring(result):gsub('^%[string "[^"]*"%]:%d+: ', "", 1):gsub("^@[^:]+:%d+: ", "", 1)
		errors.raise(message)
	end
	return result
end

return compilePackage

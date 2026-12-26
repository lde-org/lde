const sea = require("sea")
const fs = require("fs")
const path = require("path")
const ansi = require("ansi")

const features = require("lde-core.package.features")

const nativeext = require("lde-core.package.nativeext")

const errors = require("lde-core.error")
const toolchain = require("lde-core.global.toolchain")

const timings = require("lde-core.util.timings")

const bundlePackage = require("lde-core.package.bundle")
const exportScanner = require("lde-core.package.exports")

---@param package lde.Package
---@param targetName? string # release target to cross-compile for (e.g. "windows-x86-64"); nil = native
---@param opts? { shared: boolean?, isServed: boolean? } # shared: link a shared library exporting the package's `---@export` functions; isServed: a web app for `lde run`
local function compilePackage(package, targetName, opts)
	const isShared = opts ~= nil and opts.shared == true
	-- Resolved up front so a typo'd --target fails before any build/install work; a target matching the host is a native build.
	local target
	if targetName then
		const resolved, terr = sea.getTarget(targetName)
		if not resolved then
			errors.raise(terr)
		end ---@cast resolved -nil
		target = resolved
		if sea.isHostTarget(target) then
			target = nil
		end
	end

	-- The whole pipeline (build.lua, rockspec native modules, sea.compile) reads the current target so native dependencies are built for the target, not the host.
	toolchain.setTarget(target)
	features.setTarget(target)

	-- Cross-compiling selects the target's suffixes; a native build selects the host's.
	const nativeExts = nativeext.extsFor(target ? target.platform : nativeext.hostPlatform())

	const ok, result = pcall(function()
		-- iOS compiles only through Xcode's SDK on a Mac; fail before building
		-- dependencies with a message that says what the host is missing.
		if target and target.ios and jit.os ~= "OSX" then
			errors.raise("Cannot compile for '" .. target.name
				.. "': iOS builds require macOS with Xcode (xcrun), but the host is " .. jit.os
				.. ". Compile iOS targets on a macOS runner.")
		end
		-- The package builds after its dependencies: a build script may run them.
		package:installDependencies()
		const rootBuild = timings.active()
			? timings.start("build " .. package:getName(), "build") : nil
		package:build()
		if rootBuild then timings.finish(rootBuild) end

		if target and (target.kind == "apk" or target.kind == "aab") then
			const bundleHandle = timings.active()
				? timings.start("bundle " .. package:getName(), "bundle") : nil
			-- Native libraries are not embedded in the bundle: they are linked into
			-- libmain.so (an artifact with no recoverable objects still ships in the
			-- APK's native library directory), so compileAPK handles them itself.
			local bundle = bundlePackage(package, { native = false })
			if bundleHandle then timings.finish(bundleHandle) end
			if type(bundle) ~= "string" then
				errors.raise("Cannot compile APK: bundle did not produce a Lua chunk")
			end
			assert(type(bundle) == "string")
			local source = bundle

			const config = package:readConfig()
			const androidConfig = config.android or {}
			local packageName = androidConfig.package
				or ("dev.lde." .. package:getName():gsub("[^%w_]", "_"):lower())
			const seaHandle = timings.active() ? timings.start("android apk", "compile") : nil
			assert(target ~= nil)
			local libs = {}
			for _, lib in ipairs(androidConfig.libs or {}) do
				libs[#libs + 1] = path.join(package:getDir(), lib)
			end

			---@type lde.nativeext.File[]
			local nativeFiles = nativeext.scan(package:getModulesDir(), {
				exts = nativeExts,
				rootName = package:getName(),
				excludesFor = features.resolverFor(package),
			})

			-- Link the dependency tree's native code into libmain.so, exactly as the
			-- executable path does. An artifact with no recoverable objects keeps the
			-- old lib/<abi> copy; report it instead of silently dropping code.
			const staticlib = require("lde-core.package.staticlib")
			const collected = staticlib.collect(package, nativeFiles)
			for _, fallback in ipairs(collected.fellBack) do
				ansi.warning("Native library '%s' cannot be statically linked (%s); it is shipped in the APK and loaded at runtime",
					fallback.name, fallback.reason)
			end

			local modulePaths = {}
			for _, file in ipairs(nativeFiles) do modulePaths[file.name] = file.path end
			---@type { name: string, path: string }[]
			local modules = {}
			for _, fallback in ipairs(collected.fellBack) do
				modules[#modules + 1] = { name = fallback.name, path = assert(modulePaths[fallback.name]) }
			end

			const staticLink = {
				objects = collected.objects,
				libs = collected.libs,
				artifacts = collected.artifacts,
			}

			local apk = sea.compileAPK(package:getName(), source, toolchain.getCCBin(), target.name, {
				packageName = packageName,
				label = androidConfig.label or package:getName(),
				versionName = config.version,
				versionCode = androidConfig.versionCode,
				permissions = androidConfig.permissions,
				icon = androidConfig.icon and path.join(package:getDir(), androidConfig.icon) or nil,
				fullscreen = androidConfig.fullscreen,
				libs = libs,
				dex = androidConfig.dex and path.join(package:getDir(), androidConfig.dex) or nil,
				services = androidConfig.services,
				providers = androidConfig.providers,
				modules = modules,
				staticLink = staticLink,
			})
			if seaHandle then timings.finish(seaHandle) end
			return apk
		end

		if target and target.kind == "web" then
			const source = bundlePackage(package, { raw = "source" })
			assert(type(source) == "table")
			const config = package:readConfig()
			const webConfig = config.web or {}

			---@type lde.nativeext.File[]
			const nativeFiles = {}
			for _, file in ipairs(nativeext.scan(package:getModulesDir(), {
				exts = nativeExts,
				rootName = package:getName(),
				excludesFor = features.resolverFor(package),
			})) do
				const handle = io.open(file.path, "rb")
				const isWasm = handle ~= nil and handle:read(4) == "\0asm"
				if handle then handle:close() end
				if isWasm then
					nativeFiles[#nativeFiles + 1] = file
				else
					-- A prebuilt library, or one left by a dependency which is gone. An app may do without it.
					ansi.warning("Native library '%s' was not built for the web and is left out", file.name)
				end
			end

			const staticlib = require("lde-core.package.staticlib")
			const collected = staticlib.collect(package, nativeFiles)

			-- Natively this is an error of the loader, with the name in it. Here the module would just not be there.
			for _, artifact in ipairs(collected.artifacts) do
				for _, symbol in ipairs(artifact.module and {} or artifact.symbols) do
					if symbol.name:match("^luaopen_") then
						ansi.warning("'%s' has the function %s, but require(\"%s\") needs it to be named luaopen_%s",
							path.basename(assert(artifact.path)), symbol.name, artifact.name, (artifact.name:gsub("[%.-]", "_")))
					end
				end
			end

			for _, module in ipairs(source.modules) do
				if module.name == "web" or module.name == "webgpu" then
					ansi.warning("The module '%s' of this app is not used: require(\"%s\") is the one of the web host", module.name, module.name)
				end
			end

			---@type string?
			local compiler
			if #collected.objects > 0 then
				require("lde-core.global.wasmcc").ensure()
				compiler = toolchain.getCCBin()
			end

			const seaHandle = timings.active() ? timings.start("web app", "compile") : nil
			const title = webConfig.title or package:getName()
			const app = sea.compileWeb(source, compiler, {
				title = title,
				dir = package:getDir(),
				files = webConfig.files or {},
				staticLink = { objects = collected.objects, libs = collected.libs, artifacts = collected.artifacts },
			})
			require("lde-core.package.webapp").write(app,
				{ dir = package:getDir(), title = title, description = config.description }, webConfig, opts)
			if seaHandle then timings.finish(seaHandle) end
			return app
		end

		if target and target.kind == "app" then
			const bundleHandle = timings.active()
				? timings.start("bundle " .. package:getName(), "bundle") : nil
			-- Native code is linked into the app executable (iOS forbids loading
			-- code at run time), so the Lua bundle carries no native libraries.
			local bundle = bundlePackage(package, { native = false })
			if bundleHandle then timings.finish(bundleHandle) end
			if type(bundle) ~= "string" then
				errors.raise("Cannot compile an iOS app: bundle did not produce a Lua chunk")
			end
			assert(type(bundle) == "string")
			local source = bundle

			const config = package:readConfig()
			const iosConfig = config.ios or {}
			const seaHandle = timings.active() ? timings.start("ios app", "compile") : nil
			assert(target ~= nil)

			---@type lde.nativeext.File[]
			local nativeFiles = nativeext.scan(package:getModulesDir(), {
				exts = nativeExts,
				rootName = package:getName(),
				excludesFor = features.resolverFor(package),
			})

			-- Link the dependency tree's native code into the app executable. iOS
			-- cannot load libraries at run time, so an artifact with no recoverable
			-- objects is a hard error inside collect (naming this package).
			const staticlib = require("lde-core.package.staticlib")
			const collected = staticlib.collect(package, nativeFiles)
			const staticLink = {
				objects = collected.objects,
				libs = collected.libs,
				artifacts = collected.artifacts,
			}

			local app = sea.compileApp(package:getName(), source, toolchain.getCCBin(), target.name, {
				bundleId = iosConfig.bundleId,
				displayName = iosConfig.displayName or package:getName(),
				version = iosConfig.version or config.version,
				build = iosConfig.build,
				icon = iosConfig.icon and path.join(package:getDir(), iosConfig.icon) or nil,
				plist = iosConfig.plist,
				staticLink = staticLink,
			})
			if seaHandle then timings.finish(seaHandle) end
			return app
		end

		-- Raw bytecode: sea embeds it as a blob and registers lazy preload loaders, so startup only deserializes the modules a command actually requires.
		const bundleHandle = timings.active()
			? timings.start("bundle " .. package:getName(), "bundle") : nil
		---@type sea.Export[]
		const exports = {}
		---@type table<string, string>
		const exportOrigin = {}
		---@type (fun(content: string, chunkName: string): string)?
		local transform
		if isShared then
			---@param content string
			---@param chunkName string
			transform = function(content, chunkName)
				-- The Teal build keeps each .tl next to the .lua it generated; its annotations live only there.
				const tealPath = chunkName:gsub("%.lua$", ".tl")
				const tealSource = tealPath ~= chunkName and fs.read(tealPath)
				if tealSource then
					local transplanted, terr = exportScanner.transplant(content, tealSource, tealPath)
					if not transplanted then errors.raise(terr) end ---@cast transplanted -nil
					content, chunkName = transplanted, tealPath
				end

				local rewritten, found, err = exportScanner.process(content, chunkName)
				if not rewritten or not found then errors.raise(err) end ---@cast rewritten -nil
				---@cast found -nil
				for _, export in ipairs(found) do
					if exportOrigin[export.name] then
						errors.raise("export '" .. export.name .. "' is declared twice: in "
							.. exportOrigin[export.name] .. " and " .. chunkName)
					end
					exportOrigin[export.name] = chunkName
					exports[#exports + 1] = export
				end
				return rewritten
			end
		end
		local source = bundlePackage(package, { raw = true, transform = transform })
		if bundleHandle then timings.finish(bundleHandle) end

		if isShared and #exports == 0 then
			errors.raise('Cannot compile a shared library: no `---@export "C"` annotations found in ' .. package:getName())
		end

		-- sea.compile throws a raw string when the main module is missing; check first so a broken project fails cleanly. Packages named "tests" skip the entry dir via the test-fixture filter, hence the name comparison in bundlePackage.
		local mainName = source.name
		local hasMain = false
		for _, m in ipairs(source.modules) do
			if m.name == mainName then hasMain = true break end
		end
		if not hasMain then
			const bin = package:readConfig().bin
			errors.raise("Cannot compile: no entry module '" .. mainName .. "' in the bundle (is "
				.. (bin and ("src/" .. bin) or "src/init.lua") .. " present?)")
		end

		local sharedLibs = {}
		---@type sea.StaticLink?
		local staticLink = nil

		-- Same feature globs as the Lua half of the bundle, so a feature can drop a native backend as well as the Lua driving it.
		const nativeFiles = nativeext.scan(package:getModulesDir(), {
			exts = nativeExts,
			rootName = package:getName(),
			excludesFor = features.resolverFor(package),
		})

		if isShared then
			-- A shared library exports a C ABI to its host; its native modules keep the
			-- extract-and-load design (their lua_* must resolve to this library's own
			-- LuaJIT, which the POSIX link does per image).
			for _, file in ipairs(nativeFiles) do
				---@cast file lde.nativeext.File
				local content = fs.read(file.path)
				if not content then errors.raise("Could not read file: " .. file.path) end
				table.insert(sharedLibs, { name = file.name, content = content })
			end
		else
			-- Executable: link native code into the image so it needs no temp file
			-- and no dlopen. Anything without recoverable objects keeps the old
			-- embed+extract path, reported instead of silently dropping code.
			const staticlib = require("lde-core.package.staticlib")
			const collected = staticlib.collect(package, nativeFiles)
			for _, fallback in ipairs(collected.fellBack) do
				ansi.warning("Native library '%s' cannot be statically linked (%s); it is embedded and extracted at runtime",
					fallback.name, fallback.reason)
			end
			staticLink = {
				objects = collected.objects,
				libs = collected.libs,
				artifacts = collected.artifacts,
			}
			sharedLibs = collected.shared
		end

		-- sea.compile raises plain strings, surfaced as clean user-facing errors below, not "lde crashed".
		const seaHandle = timings.active() ? timings.start("sea compile", "compile") : nil
		const executable = isShared
			? sea.compileShared(mainName, source, sharedLibs, exports, toolchain.getCCBin(), targetName)
			: sea.compile(mainName, source, sharedLibs, toolchain.getCCBin(), targetName, { staticLink = staticLink })
		if seaHandle then timings.finish(seaHandle) end
		return executable
	end)
	toolchain.setTarget(nil)
	features.setTarget(nil)

	if not ok then
		local msg = tostring(result)
		-- pcall prefixes the error with its chunk position; strip it like the test framework does.
		msg = (msg:gsub('^%[string "[^"]*"%]:%d+: ', "", 1))
		msg = (msg:gsub("^@[^:]+:%d+: ", "", 1))
		errors.raise(msg)
	end ---@cast result -nil
	return result
end

return compilePackage

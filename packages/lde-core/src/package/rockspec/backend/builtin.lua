--- LuaRocks' `builtin`/`module`/`none` backend: copy Lua modules, compile native
--- ones, then install binaries and declared files.

const fs = require("fs")
local path = require("path")
const process = require("process")

const toolchain = require("lde-core.global.toolchain")
const mingw = require("lde-core.global.mingw")
const asyncBuild = require("lde-core.util.async-build")
const native = require("lde-core.package.rockspec.native")
const declared = require("lde-core.package.rockspec.declared")

const builtin = {}

--- Compiles each native module's sources to object files beside the shared
--- library, with the same include/define flags, and records them so
--- `lde compile` can link the module into the executable instead of embedding
--- the `.so`. Best effort: a failure leaves the artifact on the embed path,
--- which the compile reports.
---@param ctx lde.rockspec.BuildContext
---@param records { modname: string, destAbs: string, src: lde.rockspec.NativeModuleSpec }[]
local function writeStaticObjects(ctx, records)
	const staticlib = require("lde-core.package.staticlib")
	const ccBin = toolchain.getCCBin()
	for _, rec in ipairs(records) do
		local dir = path.dirname(rec.destAbs)
		const objDir = path.join(dir, staticlib.META_DIR, "obj", (rec.modname:gsub("[^%w]", "_")))
		if not fs.isdir(objDir) then fs.mkdirAll(objDir) end

		const objectCtx = {
			packageDir = ctx.dir,
			modulesDir = ctx.modulesDir,
			luajitPath = ctx.luajitPath,
			destAbs = rec.destAbs,
			jitOS = jit.os,
			makePath = ctx.makePath,
			targetFlag = toolchain.getTargetFlag(),
			extVars = ctx.extVars,
		}

		local objects, failed = {}, nil
		for index, sourceName in ipairs(native.asList(rec.src.sources)) do
			const source = path.join(ctx.dir, sourceName)
			-- Numbered, as two folders may have a file of the same name.
			const object = path.join(objDir, index .. "-" .. path.basename(source):gsub("%.%w+$", "") .. ".o")
			objects[#objects + 1] = object
			-- One that is there already may be of another target, or of an older version.
			const code, _, stderr = process.exec(ccBin,
				native.gccObjectArgs(rec.src, objectCtx, source, object),
				{ env = ctx.toolchainEnv(), stdout = "pipe", stderr = "pipe" })
			if code ~= 0 then
				failed = stderr or ("exited with code " .. tostring(code))
				break
			end
		end

		if not failed then
			staticlib.writeMeta(dir, path.basename(rec.destAbs), {
				objects = objects,
				libs = native.linkLibArgs(rec.src, objectCtx),
				libdirs = {},
			})
		end
	end
end

---@param ctx lde.rockspec.BuildContext
---@return boolean?, string?, lde.install.DeferredBuild?
function builtin.run(ctx)
	local ok, err = declared.installModules(ctx.modules, ctx.modulesDir, ctx.dir)
	if not ok then return nil, err end

	---@type { child: process.Child, modname: string, code: number? }[]
	const nativeChildren = {}
	---@type { modname: string, destAbs: string, src: lde.rockspec.NativeModuleSpec }[]
	const staticRecords = {}
	for modname, src in pairs(ctx.nativeModules) do
		-- LuaJIT uses .so on macOS too (its default cpath is ?.so), and rockspec
		-- build systems like luke hardcode .so in their install phase.
		local ext = jit.os == "Windows" and "dll" or "so"
		local destAbs = path.join(ctx.modulesDir, modname:gsub("%.", path.separator) .. "." .. ext)
		const destDir = path.dirname(destAbs)
		if not fs.isdir(destDir) then fs.mkdirAll(destDir) end
		staticRecords[#staticRecords + 1] = { modname = modname, destAbs = destAbs, src = src }

		mingw.ensureMingw()
		const gccArgs = native.gccArgs(src, {
			packageDir = ctx.dir,
			modulesDir = ctx.modulesDir,
			luajitPath = ctx.luajitPath,
			destAbs = destAbs,
			jitOS = jit.os,
			makePath = ctx.makePath,
			targetFlag = toolchain.getTargetFlag(),
			extVars = ctx.extVars,
		})

		-- Async mode (the install build pass): spawn gcc without blocking so
		-- independent rocks compile concurrently; the caller polls and then runs
		-- the finalizer below.
		local ccBin = toolchain.getCCBin()
		const spawnOpts = { env = ctx.toolchainEnv(), stdout = "pipe", stderr = "pipe" }
		if asyncBuild.isActive() then
			local child, serr = process.spawn(ccBin, gccArgs, spawnOpts)
			if not child then
				return nil, "Failed to compile native module '" .. modname .. "': " .. (serr or "spawn failed")
			end
			nativeChildren[#nativeChildren + 1] = { child = child, modname = modname }
		else
			local code, _, stderr = process.exec(ccBin, gccArgs, spawnOpts)
			if code ~= 0 then
				local msg = (stderr ~= "" and stderr) or ("exited with code " .. tostring(code))
				return nil, "Failed to compile native module '" .. modname .. "': " .. msg
			end
		end
	end

	-- child:poll() reaps the process on POSIX, so exit codes are captured in
	-- pollNative; wait() here only drains the pipes.
	---@return boolean?
	---@return string?
	local function finishNative()
		for _, nc in ipairs(nativeChildren) do
			local code = nc.code
			local stderr
			if code == nil then
				code, _, stderr = nc.child:wait()
			else
				_, _, stderr = nc.child:wait()
			end
			if code ~= 0 then
				local msg = (stderr ~= "" and stderr) or ("exited with code " .. tostring(code))
				return nil, "Failed to compile native module '" .. nc.modname .. "': " .. msg
			end
		end

		local ok2, err2 = declared.installFiles(ctx.binScripts, ctx.outputDir, ctx.dir, false)
		if not ok2 then return nil, err2 end
		declared.installLuaSources(ctx.installLuaFiles, ctx.modulesDir, ctx.dir)
		ok2, err2 = declared.installFiles(ctx.installLibFiles, ctx.modulesDir, ctx.dir, true)
		if not ok2 then return nil, err2 end
		declared.copyDirectories(ctx.spec.build.copy_directories or {}, ctx.modulesDir, ctx.dir)

		if #staticRecords > 0 then writeStaticObjects(ctx, staticRecords) end

		fs.write(ctx.stampFile, ctx.buildStamp)
		return true
	end

	if #nativeChildren > 0 then
		---@return boolean?
		local function pollNative()
			for _, nc in ipairs(nativeChildren) do
				if nc.code == nil then
					local code = nc.child:poll()
					if code == nil then return nil end
					nc.code = code
				end
			end
			return true
		end
		return nil, nil, { poll = pollNative, finalize = finishNative }
	end
	return finishNative()
end

return builtin

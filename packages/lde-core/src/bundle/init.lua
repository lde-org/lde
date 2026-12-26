const sea = require("sea")
const fs = require("fs")
const path = require("path")

const install = require("lde-core.install")
const build = require("lde-core.build")
const builder = require("lde-core.native.builder")

const features = require("lde-core.package.features")

const nativeext = require("lde-core.native.extensions")

const errors = require("lde-core.base.error")
const toolchain = require("lde-core.native.toolchain")

const stringEscapes = {
	["\\"] = "\\\\",
	['"'] = '\\"',
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
	["\a"] = "\\a",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\v"] = "\\v"
}

---@param s string
local function escapeString(s)
	return (string.gsub(s, '[\\\"\n\r\t\a\b\f\v]', stringEscapes))
end

---@param c string
local function escapeByte(c)
	const b = string.byte(c)
	if b >= 32 and b < 127 and c ~= '"' and c ~= '\\' then
		return c
	end
	return string.format("\\x%02x", b)
end

---@param s string
local function escapeBytes(s)
	return (string.gsub(s, ".", escapeByte))
end

---@param relativePath string
local function isTestFile(relativePath)
	return relativePath:match("%.test%.lua$") ~= nil
end

---@param content string
---@param chunkName string
---@param strip boolean?
---@param file string? # What the user knows it as
local function compileBytecode(content, chunkName, strip, file)
	const fn, err = loadstring(content, chunkName)
	if not fn then
		-- The compiler says [string "<name>"]:12: message.
		const line, message = (err or ""):match("^%[string .-\"%]:(%d+): (.*)$")
		if file and line then errors.raise("Failed to compile " .. file .. ":" .. line .. ": " .. message) end
		errors.raise("Failed to compile " .. chunkName .. ": " .. (err or "unknown error"))
	end ---@cast fn -nil
	return string.dump(fn, strip)
end

---@param projectName string
---@param dir string
---@param out lde.bundle.File[]
---@param excludes string[]? # module-relative globs a feature flag drops
---@param transform (fun(content: string, chunkName: string): string)?
local function bundleDir(projectName, dir, out, excludes, transform)
	for relativePath in fs.scan(dir, "**" .. path.separator .. "*.lua") do
		if isTestFile(relativePath) or features.isExcluded(relativePath, excludes) then
			goto continue
		end

		local absPath = path.join(dir, relativePath)
		local content = fs.read(absPath)
		if not content then
			errors.raise("Could not read file: " .. absPath)
		end ---@cast content -nil
		if transform then content = transform(content, absPath) end

		local dotted   = relativePath:gsub(path.separator, "."):gsub("%.lua$", "")
		const stripped = dotted:gsub("%.?init$", "")
		---@type string[]
		local names = {}
		if stripped ~= dotted then
			-- X/init.lua answers to both "X" and "X.init"; rocks rely on the second spelling (lgi does require("lgi.init")).
			names[#names + 1] = stripped ~= "" and (projectName .. "." .. stripped) or projectName
			names[#names + 1] = projectName .. "." .. dotted
		else
			names[#names + 1] = projectName .. "." .. dotted
		end

		out[#out + 1] = { names = names, content = content, file = path.join(projectName, relativePath) }

		::continue::
	end
end

-- `bin` in the manifest is a path relative to the built modules dir, so "main.lua" is bundled as "<name>.main" and "init.lua" as the package name; without `bin` the entry is src/init.lua (also the package name).
---@param package lde.Package
local function entryModuleName(package)
	local name = package:getName()
	const bin = package:readConfig().bin
	if not bin then return name end

	local dotted = bin:gsub("%.lua$", ""):gsub("%.tl$", "")
	dotted = dotted:gsub("[/\\]", "."):gsub("%.?init$", "")
	if dotted == "" then return name end
	return name .. "." .. dotted
end

---@param package lde.Package
---@param opts { bytecode: boolean?, raw: (boolean|"source")?, native: boolean?, features: lde.Package.Config.FeatureFlag[]?, transform: (fun(content: string, chunkName: string): string)?, platform: string? }
---@return string|{ name: string, modules: { name: string, code: string }[] }
local function bundleModules(package, opts)
	const useBytecode = opts.bytecode or opts.raw
	const raw = opts.raw

	---@class lde.bundle.File
	---@field names string[] # every name this file answers to, best first
	---@field content string
	---@field file string? # Its path in target/

	--- When both spellings of a name exist, package.path resolves ?.lua first, so a rock's plain X.lua must claim the plain name before a directory's init.lua can.
	---@type lde.bundle.File[]
	const topFiles = {}
	---@type lde.bundle.File[]
	local dirFiles = {}
	local modulesDir = package:getModulesDir()
	local mainName = entryModuleName(package)

	-- Each entry in target/ is filtered by the globs its own features turn on, so a package can ship several platform backends but only deploy the one that runs.
	const excludesFor = features.resolverFor(package, opts.features)

	for entry in fs.readdir(modulesDir) do
		local p = path.join(modulesDir, entry.name)
		if entry.name == "tests" and package:getName() ~= "tests" then
			-- target/tests is the package's test-only dir and must never end up in a bundle; a package *named* "tests" owns its own module dir there — keep it.
			goto continue
		end
		if entry.name:sub(1, 1) == "." then
			-- Dot entries are lde's markers and build scripts' caches (a library built for each target): no require names them.
			goto continue
		end

		if fs.isdir(p) then
			const excludes = excludesFor(entry.name)
			bundleDir(entry.name, p, dirFiles, excludes, entry.name == package:getName() and opts.transform or nil)
		elseif entry.name:match("%.lua$") and not isTestFile(entry.name) then
			-- A rock's flat module (target/X.lua) is keyed by its own name, how a dependency alias spells it in the lockfile.
			if not features.isExcluded(entry.name, excludesFor(entry.name:gsub("%.lua$", ""))) then
				local content = fs.read(p)
				if content then
					local moduleName = entry.name:gsub("%.lua$", "")
					topFiles[#topFiles + 1] = { names = { moduleName }, content = content }
				end
			end
		end
		::continue::
	end

	-- A file keeps its own body under each name: pointing X.init at module "X" would recurse the moment X.lua forwards to X/init.lua, which is exactly what lgi ships.
	---@type table<string, string>
	const files = {}
	---@type table<string, string>
	const sourceOf = {}
	const ownPrefix = package:getName() .. path.separator
	---@type table<string, string[]>
	const fileAliases = {}
	---@type table<string, boolean>
	const claimed = {}
	---@param rec lde.bundle.File
	local function claim(rec)
		local primary
		for _, name in ipairs(rec.names) do
			if not claimed[name] then
				claimed[name] = true
				if not primary then
					primary = name
				else
					local list = fileAliases[primary]
					if not list then
						list = {}
						fileAliases[primary] = list
					end
					list[#list + 1] = name
				end
			end
		end
		if primary then
			files[primary] = rec.content
			const file = rec.file
			if file and file:sub(1, #ownPrefix) == ownPrefix then
				sourceOf[primary] = path.join("src", file:sub(#ownPrefix + 1))
			else
				sourceOf[primary] = file
			end
		end
	end
	for _, rec in ipairs(topFiles) do claim(rec) end
	for _, rec in ipairs(dirFiles) do
		if #rec.names == 1 then claim(rec) end
	end
	for _, rec in ipairs(dirFiles) do
		if #rec.names > 1 then claim(rec) end
	end

	if raw then
		-- Each module's bytecode is kept separate so the C side can deserialize it lazily on first require() instead of parsing the whole module graph at startup.
		local modules = {}
		for moduleName, content in pairs(files) do
			-- Also compiled where the source is what is wanted: a syntax error is for the build to report.
			const bytecode = compileBytecode(content, moduleName, nil, sourceOf[moduleName])
			modules[#modules + 1] = {
				name = moduleName,
				code = raw == "source" and content or bytecode,
				aliases = fileAliases[moduleName]
			}
		end
		return { name = mainName, modules = modules }
	end

	-- Native modules (.so/.dll/.dylib) are embedded as raw bytes and extracted next to the bundle at load time so `require` resolves through package.cpath as in a normal project. They use the suffixes of the platform the bundle is for.
	---@type table<string, string> # cpath-relative path ("cmod/core.so") -> bytes
	const nativeFiles = {}
	for _, file in ipairs(opts.native == false and {} or nativeext.scan(modulesDir, {
		exts = nativeext.extsFor(opts.platform or nativeext.hostPlatform()),
		rootName = package:getName(),
		excludesFor = excludesFor,
	})) do
		const content = fs.read(file.path)
		if content then
			nativeFiles[file.cpath] = content
		end
	end

	local parts = {}
	if next(nativeFiles) then
		-- Binary bytes use a short string with \xNN escapes, NOT a long string: the Lua lexer normalizes \r and \r\n to \n inside long strings, which would silently corrupt the .so.
		local entries = {}
		for relPath, content in pairs(nativeFiles) do
			entries[#entries + 1] = string.format('\t["%s"] = "%s"', relPath, escapeBytes(content))
		end
		table.sort(entries)
		parts[#parts + 1] = table.concat({
			"local __lde_native = {",
			table.concat(entries, ",\n"),
			"}",
			"do",
			"\tlocal __lde_sep = package.config:sub(1, 1)",
			'\tlocal __lde_src = (debug.getinfo(1, "S").source or ""):gsub("^@", "")',
			'\tlocal __lde_dir = __lde_src:match("^(.*)[/\\\\]") or "."',
			'\tlocal __lde_libdir = __lde_dir .. __lde_sep .. ".lde-native"',
			"\tlocal __lde_mkdir = function(d)",
			'\t\tif __lde_sep == "/" then',
			'\t\t\tos.execute(\'mkdir -p "\' .. d .. \'"\')',
			"\t\telse",
			'\t\t\tos.execute(\'mkdir "\' .. d .. \'"\')',
			"\t\tend",
			"\tend",
			"\t__lde_mkdir(__lde_libdir)",
			"\t-- Unchanged libraries are left alone: another thread may have mapped the file, and",
			"\t-- writing it in place would corrupt that mapping. A changed library is written",
			"\t-- beside it and renamed over it, so the old inode stays intact for existing maps.",
			"\tfor __lde_name, __lde_bytes in pairs(__lde_native) do",
			'\t\tlocal __lde_file = __lde_libdir .. __lde_sep .. __lde_name:gsub("/", __lde_sep)',
			'\t\tlocal __lde_d = __lde_file:match("^(.*)[/\\\\]")',
			"\t\tif __lde_d and __lde_d ~= __lde_libdir then __lde_mkdir(__lde_d) end",
			"\t\tlocal __lde_same = false",
			'\t\tlocal __lde_old = io.open(__lde_file, "rb")',
			"\t\tif __lde_old ~= nil then",
			'\t\t\tif __lde_old:seek("end") == #__lde_bytes then',
			'\t\t\t\t__lde_old:seek("set", 0)',
			'\t\t\t\t__lde_same = __lde_old:read("*a") == __lde_bytes',
			"\t\t\tend",
			"\t\t\t__lde_old:close()",
			"\t\tend",
			"\t\tif not __lde_same then",
			'\t\t\tlocal __lde_tmp = __lde_file .. ".tmp"',
			'\t\t\tlocal __lde_f = assert(io.open(__lde_tmp, "wb"))',
			"\t\t\t__lde_f:write(__lde_bytes)",
			"\t\t\t__lde_f:close()",
			"\t\t\tif not os.rename(__lde_tmp, __lde_file) then",
			"\t\t\t\tos.remove(__lde_file)",
			"\t\t\t\tassert(os.rename(__lde_tmp, __lde_file))",
			"\t\t\tend",
			"\t\tend",
			"\tend",
			'\tpackage.cpath = __lde_libdir .. __lde_sep .. "?.so;" .. __lde_libdir .. __lde_sep .. "?.dll;" .. __lde_libdir .. __lde_sep .. "?.dylib;" .. package.cpath',
			"end",
		}, "\n") .. "\n"
	end
	for moduleName, content in pairs(files) do
		if useBytecode then
			content = escapeBytes(compileBytecode(content, moduleName, nil, sourceOf[moduleName]))
		else
			content = escapeString(content)
		end

		local loader
		if moduleName == mainName then
			-- Loaded eagerly so the final call can pass args through.
			loader = string.format('load("%s", "@%s")', content, moduleName)
		else
			-- Defer deserialization to first require() so trivial commands don't pay for the whole module graph; the modname vararg is forwarded because modules use (...), e.g. lde-core sets package.loaded[(...)] = lde.
			loader = string.format('function(...) return load("%s", "@%s")(...) end', content, moduleName)
		end

		-- Aliases (X/init.lua answers to "X" and "X.init") share one loader: emitting the file twice would double its bytes, and aliasing to package.preload[moduleName] would recurse when a sibling X.lua owns that name.
		local list = fileAliases[moduleName]
		if list and #list > 0 then
			const var = "__lde_load_" .. moduleName:gsub("%W", "_")
			parts[#parts + 1] = "local " .. var .. " = " .. loader
			parts[#parts + 1] = string.format('package.preload["%s"] = %s', moduleName, var)
			for _, alias in ipairs(list) do
				parts[#parts + 1] = string.format('package.preload["%s"] = %s', alias, var)
			end
		else
			parts[#parts + 1] = string.format('package.preload["%s"] = %s', moduleName, loader)
		end
	end

	-- A state that only wants the modules -- a worker thread a compiled program started, through the
	-- `lde_preload` it exports -- has them registered now and does not run the program again.
	parts[#parts + 1] = 'if rawget(_G, "LDE_PRELOAD_ONLY") then return end'
	parts[#parts + 1] = string.format('return package.preload["%s"](...)', mainName)

	local result = table.concat(parts, "\n") .. "\n"

	if useBytecode then
		-- A dumped chunk carries its source name, so loadfile's actual path would be ignored
		-- and native libraries extracted beside the cwd instead. Stripping the outer debug
		-- info makes LuaJIT keep the chunk name the loader passed; module chunks keep theirs.
		result = compileBytecode(result, package:getName(), true)
	end

	return result
end

---@param package lde.Package
---@param opts { bytecode: boolean?, raw: (boolean|"source")?, native: boolean?, features: lde.Package.Config.FeatureFlag[]?, transform: (fun(content: string, chunkName: string): string)?, target: string? }? # transform rewrites each of the package's own modules (not its dependencies) before bundling; native = false leaves native libraries out, for a caller that ships them itself; target builds the package and its dependencies for another machine (e.g. "android-aarch64") first and embeds the native libraries built for it
---@return string|{ name: string, modules: { name: string, code: string }[] }
local function bundlePackage(package, opts)
	opts = opts or {}
	if opts.target == nil then return bundleModules(package, opts) end

	const target, terr = sea.getTarget(opts.target)
	if not target then
		errors.raise(terr)
	end ---@cast target -nil
	-- A target matching the host is a native build, as with `lde compile`.
	const cross = not builder.get():isHostTarget(target)

	-- The build scripts and rockspec native modules read the current target, so the dependencies are built for it rather than for the host; the target is cleared again whatever happens.
	if cross then
		toolchain.setTarget(target)
		features.setTarget(target)
	end
	const ok, result = pcall(function()
		install.dependencies(package)
		build.run(package)
		return bundleModules(package, {
			bytecode = opts.bytecode,
			raw = opts.raw,
			native = opts.native,
			features = opts.features,
			transform = opts.transform,
			platform = target.platform,
		})
	end)
	if cross then
		toolchain.setTarget(nil)
		features.setTarget(nil)
	end
	if not ok then error(result, 0) end
	return result
end

return bundlePackage

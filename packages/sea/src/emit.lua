--- Emits the C launcher source for a bundled Lua or LuaJIT bytecode payload:
--- embeds the shared libraries and bytecode blobs and wires up package.preload
--- and the ffi.load shim. Driven by sea.compile in the sea facade.

const path = require("path")
const env = require("env")
const fs = require("fs")
const util = require("util")

const emit = {}

const CEscapes = {
	["\a"] = "\\a",
	["\b"] = "\\b",
	["\f"] = "\\f",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t",
	["\v"] = "\\v",
	['"'] = '\\"',
	["\\"] = "\\\\"
}

---Sanitise a library name so it is safe to use as a C identifier.
---@param name string
local function safeIdent(name)
	return (string.gsub(name, "[^%w]", "_"))
end

--- C declarations linking the file at `asmPath` into the binary between
--- `<sym>_start` and `<sym>_end`. Mach-O prefixes C symbols with `_`. On ELF
--- the symbols are hidden so a shared library never exports them (two
--- lde-built libraries in one process would otherwise both define them).
--- The leading blank line puts the `#if` at the start of a line.
---@param sym string
---@param asmPath string # forward slashes, quotes escaped
local function incbinDecl(sym, asmPath)
	const template = [[

#if defined(__APPLE__)
__asm__(".globl _SYM_start\n_SYM_start:\n.incbin \"PATH\"\n.globl _SYM_end\n_SYM_end:\n");
#elif defined(__ELF__)
__asm__(".globl SYM_start\n.hidden SYM_start\nSYM_start:\n.incbin \"PATH\"\n.globl SYM_end\n.hidden SYM_end\nSYM_end:\n");
#else
__asm__(".globl SYM_start\nSYM_start:\n.incbin \"PATH\"\n.globl SYM_end\nSYM_end:\n");
#endif
extern const unsigned char SYM_start[];
extern const unsigned char SYM_end[];
]]
	-- Function replacements: a `%` in the path must stay literal.
	return (template:gsub("SYM", || -> sym):gsub("PATH", || -> asmPath))
end

--- Every name a Lua program may call `ffi.load` with for a library embedded or
--- statically linked from the package tree: its dotted module name, the leaf
--- name, the bare name without a `lib` prefix, and the platform's file names.
---@param name string
---@return string[]
local function ffiAliases(name)
	const aliases = { name }
	const leaf = name:match("[^.]+$") or name -- e.g. "libcurl"
	const bare = leaf:match("^lib(.+)$") or leaf -- e.g. "curl"
	aliases[#aliases + 1] = leaf
	aliases[#aliases + 1] = leaf .. ".so"
	aliases[#aliases + 1] = leaf .. ".dylib"
	aliases[#aliases + 1] = leaf .. ".dll"
	aliases[#aliases + 1] = bare
	return aliases
end
emit.ffiAliases = ffiAliases

--- A C string literal holding `s`, for embedding generated Lua source in the C
--- launcher. Escapes the characters `string.format("%q", ...)` leaves C-hostile.
---@param s string
---@return string
function emit.cString(s)
	return '"' .. s:gsub(".", CEscapes) .. '"'
end

--- One `ffi.load` remap: a library name and either the extracted file holding it,
--- or `static` when it was linked into the image and resolves through `ffi.C`.
---@class sea.emit.FfiShimEntry
---@field alias string
---@field file string?
---@field static boolean?

--- The Lua chunk that remaps `ffi.load`: embedded libraries go to their extracted
--- file, statically linked ones to the default handle. Empty when there is
--- nothing to remap.
---@param entries sea.emit.FfiShimEntry[]
---@return string
function emit.ffiShimSource(entries)
	if #entries == 0 then return "" end

	const mapEntries = {}
	for _, entry in ipairs(entries) do
		mapEntries[#mapEntries + 1] = entry.static
			and string.format('["%s"]=true', entry.alias)
			or string.format('["%s"]="%s"', entry.alias, entry.file)
	end

	return util.dedent(string.format([[
			do
				local _ffi = require("ffi")
				local _map = {%s}
				local _tmpdir
				for _, v in pairs(_map) do
					if v ~= true then
						if _ffi.os == "Windows" then
							_tmpdir = os.getenv("TEMP") or os.getenv("TMP") or "C:\\Windows\\Temp"
						else
							_tmpdir = os.getenv("TMPDIR") or "/tmp"
						end
						_tmpdir = _tmpdir:gsub("[\\\\/]+$", "")
						break
					end
				end
				if _tmpdir then
					for k, v in pairs(_map) do
						if v ~= true then _map[k] = _tmpdir .. "/" .. v end
					end
				end
				local _orig = _ffi.load
				_ffi.load = function(name, ...)
					local remap = _map[name] or _map[name:match("[^/\\\\]+$")]
					-- A statically linked library lives in the process image; the
					-- default handle resolves its exported symbols without a file.
					if remap == true then return _ffi.C end
					return _orig(remap or name, ...)
				end
			end
		]], table.concat(mapEntries, ", ")))
end

---@class sea.emit.StaticModules
---@field decls string # `extern luaopen_*` declarations
---@field preloads string # `package.preload` registrations; the table is at the stack top

---@class sea.emit.Artifact
---@field name string # module name, as the native scan names it
---@field path string? # the shared library
---@field symbols { name: string, kind: "func" | "data" }[] # every export, sorted by name
---@field module string? # `luaopen_*` symbol when the artifact is a C module

--- C modules linked into the image: their `luaopen_*` is registered in
--- `package.preload` directly, so `require` reaches it without dlopen.
---@param artifacts sea.emit.Artifact[]
---@return sea.emit.StaticModules
function emit.staticModulePreloads(artifacts)
	const decls, preloads = {}, {}
	for _, artifact in ipairs(artifacts) do
		if artifact.module then
			decls[#decls + 1] = string.format("extern int %s(lua_State*);", artifact.module)
			preloads[#preloads + 1] = string.format(
				'\tlua_pushcfunction(L, %s);\n\tlua_setfield(L, -2, "%s");',
				artifact.module, string.gsub(artifact.name, ".", CEscapes))
		end
	end
	return { decls = table.concat(decls, "\n"), preloads = table.concat(preloads, "\n") }
end

---@class sea.emit.StaticSymbols
---@field includes string # extra #include the declarations need
---@field decls string # symbol externs, `lde_sym_entry` tables and `lde_register_syms()`
---@field register string # call registering the tables; empty when there are none
---@field aliases string[] # `ffi.load` names the artifacts answer to

--- Every statically linked artifact's export table is registered in the LuaJIT
--- fork's symbol registry, which `ffi.C` consults. `ffi.load("lpeg")` therefore
--- resolves through the default handle, and a C module's `luaopen_*` is
--- reachable as `ffi.C.luaopen_*` as well. The registration function also
--- points `lj_clib_resolver` at `lde_sym`, so `ffi.C` finds LuaJIT's own API in
--- an executable that exports no lua_* symbols. It must run before the first
--- `lua_State` is created.
---@param artifacts sea.emit.Artifact[]
---@param withPreload boolean? the generated C defines `lde_preload` (an executable, not a shared library)
---@return sea.emit.StaticSymbols
function emit.staticSymbols(artifacts, withPreload)
	const aliases = {}
	---@type table<string, "func" | "data">
	const kinds = {}
	---@type table<string, boolean>
	const moduleSymbols = {}
	for _, artifact in ipairs(artifacts) do
		for _, alias in ipairs(ffiAliases(artifact.name)) do
			aliases[#aliases + 1] = alias
		end
		if artifact.module then moduleSymbols[artifact.module] = true end
		for _, sym in ipairs(artifact.symbols) do
			-- Several artifacts can export the same name; one declaration serves
			-- all tables, and a function declaration is the safe choice.
			if kinds[sym.name] ~= "func" then kinds[sym.name] = sym.kind end
		end
	end

	const declNames = {}
	for name in pairs(kinds) do
		-- staticModulePreloads declares `luaopen_*` with the lua_State signature
		-- its registration needs; a second extern here would conflict.
		if not moduleSymbols[name] then declNames[#declNames + 1] = name end
	end
	table.sort(declNames)
	const symDecls = {}
	for _, name in ipairs(declNames) do
		symDecls[#symDecls + 1] = kinds[name] == "func"
			and string.format("extern void %s(void);", name)
			or string.format("extern char %s[];", name)
	end

	const symTables, symRegistrations = {}, {}
	for index, artifact in ipairs(artifacts) do
		const symbols = artifact.symbols
		if #symbols > 0 then
			const id = "lde_syms_" .. index
			const entries = {}
			for _, sym in ipairs(symbols) do
				entries[#entries + 1] = string.format('\t{ "%s", (void *)%s },', sym.name, sym.name)
			end
			symTables[#symTables + 1] = string.format(
				"static const lde_sym_entry %s_entries[] = {\n%s\n};\n"
					.. "static lde_sym_table %s_table = { %s_entries, %d, NULL };",
				id, table.concat(entries, "\n"), id, id, #symbols)
			symRegistrations[#symRegistrations + 1] = string.format("\tlde_sym_register(&%s_table);", id)
		end
	end

	if withPreload then
		-- A worker thread's Lua state loads the program's bundled modules through `lde_preload`.
		-- Registering it in the same table `ffi.C` consults makes it reachable from a state that
		-- was not the one the program started in.
		-- The declaration carries the definition's export attribute: clang rejects a later
		-- definition that adds `dllexport` to a function already declared without it.
		symDecls[#symDecls + 1] = "#ifdef _WIN32\n__declspec(dllexport)\n#else\n"
			.. "__attribute__((visibility(\"default\")))\n#endif\nextern void lde_preload(lua_State*);"
		symTables[#symTables + 1] = "static const lde_sym_entry lde_preload_entries[] = {\n"
			.. "\t{ \"lde_preload\", (void *)lde_preload },\n};\n"
			.. "static lde_sym_table lde_preload_table = { lde_preload_entries, 1, NULL };"
		symRegistrations[#symRegistrations + 1] = "\tlde_sym_register(&lde_preload_table);"
	end

	const decls = table.concat(symDecls, "\n") .. "\n"
		.. table.concat(symTables, "\n") .. [[

static void lde_register_syms(void) {
	static int done;
	if (done) return;
	done = 1;
	lj_clib_resolver = lde_sym;
]] .. table.concat(symRegistrations, "\n") .. [[

}
]]

	return {
		includes = "#include \"lde_sym.h\"\n",
		decls = decls,
		register = "lde_register_syms();",
		aliases = aliases,
	}
end

---@class sea.emit.Parts
---@field includes string # extra #includes the declarations need
---@field decls string # file-scope declarations: embedded blobs, module table, loader helpers
---@field startup string # statements run before the lua_State exists (extract embedded libs); `return 1` on failure
---@field shim string # statements run right after luaL_openlibs (ffi.load remap); `return 1` on failure
---@field preloads string # statements registering every module in package.preload, which must be at the stack top
---@field main string # main module name, C-escaped
---@field shimRun string? # statements that install the ffi.load remap in a state
---@field syms string # statement registering static FFI symbol tables (before any lua_State)
---@field registersAll boolean? # whether preloads registers every module itself

--- The launcher pieces shared by the executable (emit.buildSource) and the
--- shared library (sea.glue) entry points.
---@param main string # name used as the chunk label
---@param source string|{ name: string, modules: { name: string, code: string, aliases: string[]? }[] } # bundled lua: source string, LuaJIT bytecode string, or a raw bytecode table (bundlePackage { raw = true })
---@param sharedLibs { name: string, content: string }[]
---@param platform string # "linux" | "windows" | "macos" | "freebsd"
---@param salt string? # mixed into extracted library names, so two binaries never share one copy of a native module
---@param staticLink sea.StaticLink? # native code linked into the image, not embedded
---@return sea.emit.Parts
function emit.buildParts(main, source, sharedLibs, platform, salt, staticLink, withPreload)
	const libExt = platform == "windows" and "dll" or "so"

	-- For each shared library, emit a uint8_t array and the write+preload logic.
	-- The path is deterministic: /tmp/lde-lib-<name>-<hash>.so so that
	-- the file is only written once across runs with identical content.
	-- The OS loads one copy per path, and a native module that resolved its
	-- lua_* from one lde library's LuaJIT must not be reused by another's.
	local libDecls = {}    -- top-level C declarations (arrays + path strings)
	local libStartup = {}  -- code that runs before lua_State is created
	local libPreloads = {} -- package.preload registrations
	local ffiShimEntries = {} -- name -> extracted path (string) or ffi.C marker (true)

	for _, lib in ipairs(sharedLibs or {}) do
		local id                            = safeIdent(lib.name)
		local hash                          = util.hash(lib.content .. (salt or ""))
		const libFileName                   = string.format("lde-lib-%s-%s.%s", lib.name, hash, libExt)
		for _, alias in ipairs(ffiAliases(lib.name)) do
			ffiShimEntries[#ffiShimEntries + 1] = { alias = alias, file = libFileName }
		end

		-- Embed the library as a raw blob via an .incbin assembler directive
		-- instead of a C byte-array literal: a 1MB .so would otherwise become
		-- ~5MB of "0xNN," tokens that gcc has to lex and parse. The blob is
		-- written to the same content-addressed path the compiled binary's
		-- startup uses, so the assembler pass and the runtime share one file.
		local libPath = path.join(env.tmpdir(), libFileName)
		if not fs.exists(libPath) then
			-- Written through a private name and renamed: the path is content-addressed,
			-- so a concurrent compile (or the runtime) may read it at any moment and
			-- must never observe a half-written blob.
			local part = libPath .. ".part-" .. (tostring({}):match("0x(%x+)$") or tostring(os.time()))
			fs.write(part, lib.content)
			if not fs.exists(libPath) then fs.move(part, libPath) end
			if fs.exists(part) then fs.delete(part) end
		end

		local asmPath = libPath:gsub("\\", "/"):gsub('"', '\\"')
		libDecls[#libDecls + 1]             = incbinDecl(id .. "_lib", asmPath)
		libDecls[#libDecls + 1]             = string.format(
			'static const char %sLibraryName[] = "%s";',
			id, libFileName
		)
		libDecls[#libDecls + 1]             = string.format(
			"static char %sLibraryPath[4096];",
			id
		)

		libStartup[#libStartup + 1]         = string.format([[
	{
		snprintf(%sLibraryPath, sizeof(%sLibraryPath), "%%s/%%s", lde_tmpdir, %sLibraryName);
		FILE* f = fopen(%sLibraryPath, "rb");
		if (f == NULL) {
			f = fopen(%sLibraryPath, "wb");
			if (f == NULL) { perror("lde-sea: cannot write %s"); return 1; }
			fwrite(%s_lib_start, 1, %s_lib_end - %s_lib_start, f);
			fclose(f);
		} else {
			fclose(f);
		}
	}]], id, id, id, id, id, lib.name, id, id, id)

		local luaopenSym                    = "luaopen_" .. lib.name:gsub("[%.-]", "_")
		libPreloads[#libPreloads + 1]       = string.format([[
	lua_pushstring(L, %sLibraryPath);
	lua_pushstring(L, "%s");
	lua_pushcclosure(L, lde_loadlib_loader, 2);
	lua_setfield(L, -2, "%s");]], id, luaopenSym, string.gsub(lib.name, ".", CEscapes))
	end

	const hasLibs        = #sharedLibs > 0

	-- Native code linked into the image: C modules are registered directly, and
	-- every artifact's exports are registered for the default handle, so
	-- ffi.load resolves them without a temp file or dlopen.
	const staticArtifacts = staticLink?.artifacts or {}
	const staticParts   = emit.staticModulePreloads(staticArtifacts)
	const syms = emit.staticSymbols(staticArtifacts, withPreload)
	for _, alias in ipairs(syms.aliases) do
		ffiShimEntries[#ffiShimEntries + 1] = { alias = alias, static = true }
	end
	const registerSyms = syms.decls

	const libDeclsStr    = table.concat(libDecls, "\n") .. "\n" .. staticParts.decls
	const libTmpDirInit  = not hasLibs ? "" : [[
char lde_tmpdir[4096];
{
#ifdef _WIN32
	const char* lde_tmp_env = getenv("TEMP");
	if (!lde_tmp_env) lde_tmp_env = getenv("TMP");
	if (!lde_tmp_env) lde_tmp_env = "C:\\Windows\\Temp";
#else
	const char* lde_tmp_env = getenv("TMPDIR");
	if (!lde_tmp_env) lde_tmp_env = "/tmp";
#endif
	snprintf(lde_tmpdir, sizeof(lde_tmpdir), "%s", lde_tmp_env);
	size_t lde_tmp_len = strlen(lde_tmpdir);
	while (lde_tmp_len > 1 && (lde_tmpdir[lde_tmp_len-1] == '/' || lde_tmpdir[lde_tmp_len-1] == '\\')) {
		lde_tmpdir[--lde_tmp_len] = '\0';
	}
}
]]
	const libStartupStr  = libTmpDirInit .. table.concat(libStartup, "\n")
	const libPreloadsStr = table.concat(libPreloads, "\n") .. staticParts.preloads

	const ffiShim = emit.ffiShimSource(ffiShimEntries)

	-- Remaps ffi.load to the embedded shared libs. Kept as its own chunk
	-- (instead of being prepended to the bundle) so it works for both source
	-- and bytecode bundles.
	const shimSource = ffiShim
	local shimStartup = ""
	if shimSource ~= "" then
		shimStartup = string.format(
			'luaL_loadbuffer(L, "%s", %d, "@shim"); if (lua_pcall(L, 0, 0, 0) != LUA_OK) { fprintf(stderr, "%%s\\n", lua_tostring(L, -1)); return 1; }',
			shimSource:gsub(".", CEscapes),
			#shimSource
		)
	end

	const isRawBundle = type(source) == "table"
	const isBytecode  = not isRawBundle and (source --[[@as string]]):sub(1, 3) == "\27LJ"

	-- Link a raw byte blob into the binary (1:1 size, zero runtime decode).
	-- The path is content-addressed so recompiles of unchanged code reuse the
	-- file; returns the C declarations (asm + externs) for the blob.
	---@param content string
	local function writeBundleBlob(content)
		local hash   = util.hash(content)
		local bcPath = path.join(env.tmpdir(), "lde-bundle-" .. hash .. ".bc")
		if not fs.exists(bcPath) then
			-- Renamed into place for the same reason as the library blob below: the
			-- path is content-addressed and shared, so a concurrent link must never
			-- incbin a partially written file.
			local part = bcPath .. ".part-" .. (tostring({}):match("0x(%x+)$") or tostring(os.time()))
			fs.write(part, content)
			if not fs.exists(bcPath) then fs.move(part, bcPath) end
			if fs.exists(part) then fs.delete(part) end
			if not fs.exists(bcPath) then
				error("Failed to write bundle bytecode to " .. bcPath)
			end
		end

		-- Forward slashes keep the path valid in .incbin on Windows.
		local asmPath = bcPath:gsub("\\", "/"):gsub('"', '\\"')
		return incbinDecl("lde_bundle", asmPath)
	end

	local bundleDecls  = ""
	local loaderHelper = ""
	local filePreloads = {}
	local preloadSetup = {}
	local mainLoad     = ""

	if isRawBundle then
		-- bundlePackage raw mode: per-module bytecode is concatenated into one
		-- blob and the C side registers lazy package.preload loaders over it.
		-- Only the main entry is loaded eagerly (it needs argv); everything else
		-- deserializes on first require(), so --version/help never touch the
		-- whole module graph.
		const blobParts = {}
		const modules   = {}
		local offset    = 0
		for _, m in ipairs(source.modules) do
			modules[#modules + 1] = {
				name      = m.name,
				chunkname = "@" .. m.name,
				off       = offset,
				len       = #m.code,
				aliases   = m.aliases
			}
			blobParts[#blobParts + 1] = m.code
			offset += #m.code
		end
		bundleDecls = writeBundleBlob(table.concat(blobParts))

		local modEntries = {}
		for _, m in ipairs(modules) do
			modEntries[#modEntries + 1] = string.format(
				'\t{ "%s", "%s", %d, %d },' ,
				m.name:gsub(".", CEscapes),
				m.chunkname:gsub(".", CEscapes),
				m.off,
				m.len
			)
			-- Extra names for the same code (X/init.lua is both "X" and
			-- "X.init" through package.path). Extra rows over the same blob:
			-- the payload is embedded once, only the name lookup grows.
			for _, alias in ipairs(m.aliases or {}) do
				modEntries[#modEntries + 1] = string.format(
					'\t{ "%s", "%s", %d, %d },',
					alias:gsub(".", CEscapes),
					("@" .. alias):gsub(".", CEscapes),
					m.off,
					m.len
				)
			end
		end

		loaderHelper = string.format([[
static const struct lde_module { const char* name; const char* chunkname; size_t off; size_t len; } lde_modules[] = {
%s
};

static int lde_module_loader(lua_State* L) {
	const char* name = lua_tostring(L, 1);
	for (size_t i = 0; i < sizeof(lde_modules) / sizeof(lde_modules[0]); i++) {
		if (strcmp(name, lde_modules[i].name) == 0) {
			if (luaL_loadbuffer(L, (const char*)lde_bundle_start + lde_modules[i].off,
					lde_modules[i].len, lde_modules[i].chunkname) != LUA_OK) {
				return lua_error(L);
			}
			lua_pushvalue(L, 1); /* modules may use (...) at the top level */
			lua_call(L, 1, 1);
			return 1;
		}
	}
	return luaL_error(L, "module '%%s' not found in bundle", name);
}
]], table.concat(modEntries, "\n"))

		local mainMod
		for _, m in ipairs(modules) do
			if m.name == source.name then mainMod = m end
		end
		if not mainMod then
			error("bundle is missing the main module '" .. source.name .. "'")
		end

		for _, m in ipairs(modules) do
			local names = { m.name }
			for _, alias in ipairs(m.aliases or {}) do
				names[#names + 1] = alias
			end
			for _, name in ipairs(names) do
				if name ~= source.name then
					preloadSetup[#preloadSetup + 1] = string.format(
						'lua_pushstring(L, "%s"); lua_pushcfunction(L, lde_module_loader); lua_settable(L, -3);',
						name:gsub(".", CEscapes)
					)
				end
			end
		end

		mainLoad = string.format(
			'luaL_loadbuffer(L, (const char*)lde_bundle_start + %d, %d, "%s"); lua_setfield(L, -2, "%s");',
			mainMod.off, mainMod.len,
			mainMod.chunkname:gsub(".", CEscapes),
			mainMod.name:gsub(".", CEscapes)
		)
	elseif isBytecode then ---@cast source string
		-- LuaJIT bytecode wrapper (contains the escaped module bytecode as
		-- string constants), linked as a raw blob.
		bundleDecls = writeBundleBlob(source)

		filePreloads = {
			('luaL_loadbuffer(L, (const char*)lde_bundle_start, (size_t)(lde_bundle_end - lde_bundle_start), "@%s"); lua_setfield(L, -2, "%s");')
				:format(main:gsub(".", CEscapes), main:gsub(".", CEscapes))
		}
	else ---@cast source string
		filePreloads = {
			('luaL_loadbuffer(L, "%s", %d, "@%s"); lua_setfield(L, -2, "%s");')
				:format(
					source:gsub(".", CEscapes),
					#source,
					main:gsub(".", CEscapes),
					main:gsub(".", CEscapes)
				)
		}
	end

	const extraIncludes = { syms.includes }
	if hasLibs then
		extraIncludes[#extraIncludes + 1] = "#include <stdint.h>\n#include <string.h>\n#include <stdlib.h>\n"
	end
	if isRawBundle then
		-- lde_module_loader uses strcmp/size_t.
		extraIncludes[#extraIncludes + 1] = "#include <string.h>\n#include <stddef.h>\n"
	end
	const stdintInclude = table.concat(extraIncludes) .. "#ifndef _WIN32\n#include <unistd.h>\n#endif\n"

	-- lde_loadlib_loader: a C closure that calls package.loadlib(upvalue1, "*").
	-- Only emitted when there are shared libs to avoid dead-code warnings.
	local loadlibHelper = ""
	if hasLibs then
		loadlibHelper = [[
static int lde_loadlib_loader(lua_State* L) {
	const char* soPath = lua_tostring(L, lua_upvalueindex(1));
	const char* sym    = lua_tostring(L, lua_upvalueindex(2));
	lua_getglobal(L, "package");
	lua_getfield(L, -1, "loadlib");
	lua_pushstring(L, soPath);
	lua_pushstring(L, sym);
	if (lua_pcall(L, 2, 1, 0) != LUA_OK) {
		return luaL_error(L, "loadlib failed for %s: %s", soPath, lua_tostring(L, -1));
	}
	if (lua_type(L, -1) == LUA_TFUNCTION) {
		if (lua_pcall(L, 0, 1, 0) != LUA_OK) {
			return luaL_error(L, "init failed for %s: %s", soPath, lua_tostring(L, -1));
		}
	}
	return 1;
}
]]
	end
	-- The ffi.load remap as a chunk run in a state, reporting failure to the caller: see
	-- `emit.buildSource`'s lde_register.
	local shimRun = ""
	if shimSource ~= "" then
		shimRun = string.format(
			'if (luaL_loadbuffer(L, "%s", %d, "@shim") != LUA_OK || lua_pcall(L, 0, 0, 0) != LUA_OK) return 1;',
			shimSource:gsub(".", CEscapes),
			#shimSource
		)
	end

	return {
		includes = stdintInclude,
		-- Each block starts on a line of its own: the symbol block opens with a preprocessor
		-- directive, which only counts at the start of a line.
		decls = libDeclsStr .. "\n" .. registerSyms .. bundleDecls .. loaderHelper .. "\n" .. loadlibHelper,
		startup = libStartupStr,
		shim = shimStartup,
		shimRun = shimRun,
		syms = syms.register,
		preloads = table.concat(filePreloads, "\n\t") .. table.concat(preloadSetup, "\n\t") .. mainLoad
			.. "\n\t" .. libPreloadsStr,
		-- Whether `preloads` registers every module itself (a raw bundle), or only the main chunk,
		-- which registers the rest when it runs.
		registersAll = isRawBundle,
		main = (main:gsub(".", CEscapes)),
	}
end

---@param main string # name used as the chunk label
---@param source string|{ name: string, modules: { name: string, code: string, aliases: string[]? }[] } # see emit.buildParts
---@param sharedLibs { name: string, content: string }[]
---@param platform string # "linux" | "windows" | "macos" | "freebsd" | "ios" | "ios-simulator"
---@param staticLink sea.StaticLink? # native code linked into the image
---@param opts? { ios: boolean? } # ios: emit `lde_ios_run` (the app glue calls it on its secondary thread) instead of `main`
function emit.buildSource(main, source, sharedLibs, platform, staticLink, opts)
	const parts = emit.buildParts(main, source, sharedLibs, platform, nil, staticLink, true)
	const isIos = opts ~= nil and opts.ios == true

	-- The entry differs by platform: a desktop executable is its own process and
	-- exits from main; an iOS app is owned by UIApplicationMain on the main thread,
	-- so the Lua program runs in `lde_ios_run` on a secondary thread and returns its
	-- exit code to the glue, which ends the process.
	local entryHeader, exitCode, successCode
	if isIos then
		entryHeader = "/* Runs the Lua program on the secondary thread the iOS app glue starts after launch.\n"
			.. " * Returns the program's exit code; the glue exits the process with it. */\n"
			.. "int lde_ios_run(int argc, char** argv) {"
		exitCode = "\t\tfflush(NULL);\n\t\treturn 1;\n"
		successCode = "\tfflush(NULL);\n\treturn 0;\n"
	else
		entryHeader = "int main(int argc, char** argv) {"
		exitCode = "\t\tfflush(NULL);\n#ifdef _WIN32\n\t\treturn 1;\n#else\n\t\t_exit(1);\n#endif\n"
		successCode = "\tfflush(NULL);\n#ifdef _WIN32\n\treturn 0;\n#else\n\t_exit(0);\n#endif\n"
	end

	return parts.includes .. [[
#include <stdio.h>
#include "lauxlib.h"
#include "lualib.h"

	]] .. parts.decls .. [[

int traceback(lua_State* L) {
	const char* msg = lua_tostring(L, 1);
	if (msg == NULL) {
		msg = "(error object is not a string)";
	}

	luaL_traceback(L, L, msg, 1);
	return 1;
}

/* Registers the program's modules in a state: the ffi.load remap, then every module in
 * package.preload, without running the program. `whole` also runs a bundle chunk that registers
 * its modules when it runs, in the mode where it stops there. Returns nonzero with the error on
 * the stack when the remap fails. */
static int lde_register(lua_State* L, int whole) {
	]] .. (parts.shimRun or "") .. [[

	lua_getglobal(L, "package");
	lua_getfield(L, -1, "preload");

	]] .. parts.preloads .. [[

	]] .. (parts.registersAll and "" or [[
	if (whole) {
		lua_pushboolean(L, 1);
		lua_setglobal(L, "LDE_PRELOAD_ONLY");
		lua_getfield(L, -1, "]] .. parts.main .. [[");
		if (lua_pcall(L, 0, 0, 0) != LUA_OK) lua_pop(L, 1);
		lua_pushnil(L);
		lua_setglobal(L, "LDE_PRELOAD_ONLY");
	}
	]]) .. [[
	(void)whole;
	lua_pop(L, 2);
	return 0;
}

/* The program's modules, for a state the program makes for itself -- a worker thread's: its
 * `require` finds what the program's does. Exported, so a library finds it in the process. */
#ifdef _WIN32
__declspec(dllexport)
#else
__attribute__((visibility("default")))
#endif
void lde_preload(lua_State* L) {
	]] .. (parts.syms or "") .. [[
	if (lde_register(L, 1) != 0) lua_pop(L, 1);
}

	]] .. entryHeader .. [[
	]] .. (parts.syms or "") .. [[
	]] .. parts.startup .. [[

	lua_State* L = luaL_newstate();
	luaL_openlibs(L);

	if (lde_register(L, 0) != 0) {
		fprintf(stderr, "%s\n", lua_tostring(L, -1));
		return 1;
	}

	lua_createtable(L, argc, 0);
	for (int i = 0; i < argc; i++) {
		lua_pushstring(L, argv[i]);
		lua_rawseti(L, -2, i);
	}
	lua_setglobal(L, "arg");

	lua_getglobal(L, "package");
	lua_getfield(L, -1, "preload");
	lua_getfield(L, -1, "]] .. parts.main .. [[");

	for (int i = 1; i < argc; i++) {
		lua_pushstring(L, argv[i]);
	}

	int base = lua_gettop(L) - (argc - 1);
	lua_pushcfunction(L, traceback);
	lua_insert(L, base);

	int result = lua_pcall(L, argc - 1, 0, base);
	if (result != LUA_OK) {
		fprintf(stderr, "%s\n", lua_tostring(L, -1));
		]] .. exitCode .. [[
	}

	/* Skip lua_close: the OS reclaims the Lua state at exit, and lua_close's
	 * GC teardown costs ~0.2ms on every run. Flush stdio explicitly: on
	 * desktop _exit bypasses the C runtime's atexit flushing, and on iOS the
	 * stdio forwarder threads must see the last bytes before the glue exits. */
	]] .. successCode .. [[
}
]]
end

return emit

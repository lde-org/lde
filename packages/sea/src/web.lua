--- Web apps: a directory with the VM and the app's C code as WebAssembly, the
--- JavaScript which connects them to the browser, and the app's files.
---
--- The LuaJIT dist for the web has all of it built already, except for the C
--- code of the app and the table with which the FFI finds C functions.

const uniqueSuffix = require("util.system").uniqueSuffix
const env = require("env")
const fs = require("fs")
const path = require("path")
const process = require("process")
const util = require("util")

const Archive = util.lazy(|| -> require("archive"))

const targetModule = require("sea.target")
const wasm = require("sea.wasm")

const web = {}

---@class sea.web.Module
---@field name string
---@field code string # Lua source
---@field aliases string[]?

---@class sea.web.Options
---@field title string
---@field dir string # the package, which `files` are relative to
---@field files string[] # files and directories the app opens at run time
---@field staticLink sea.StaticLink

---@class sea.web.Library
---@field name string # for ffi.load
---@field symbols { name: string, signature: string }[]

---@param file string
---@return string
local function readFile(file)
	const content = fs.read(file)
	if not content then error("Could not read file: " .. file, 0) end ---@cast content -nil
	return content
end

--- The linker which belongs to a clang.
---@param compiler string
---@return string
function web.getLinker(compiler)
	const name = jit.os == "Windows" and "wasm-ld.exe" or "wasm-ld"
	if not compiler:find("[/\\]") then return name end
	return path.join(path.dirname(compiler), name)
end

--- Words of the app's source. A function whose name is not among them cannot be
--- called, and leaving it out lets the linker drop its code.
---@param files table<string, string>
---@return table<string, true>
local function collectNames(files)
	---@type table<string, true>
	const names = {}
	for file, content in pairs(files) do
		if not file:find("%.lua$") then goto continue end
		-- A declaration can give a function another name: `int f(int) __asm__("g")`.
		for name in content:gmatch("asm_*%s*%(%s*[\"']([%a_][%w_]*)[\"']") do names[name] = true end
		-- Declarations name everything a library has. They are the bodies of long
		-- strings given to cdef.
		const code = content:gsub("cdef%s*%(?%s*%[(=*)%[.-%]%1%]", "")
		for name in code:gmatch("[%a_][%w_]*") do names[name] = true end
		::continue::
	end
	return names
end

const FLAG_FR2 = 0x08

--- A module as the page loads it: compiled, since the browser would do that on every start, with a
--- compiler that is itself interpreted there. It keeps its lines and the name it has as a file.
---@param code string
---@param file string
---@return string
function web.compileModule(code, file)
	const chunk, err = loadstring(code, "@./" .. file)
	if not chunk then error(err, 0) end ---@cast chunk -nil
	const bytecode = string.dump(chunk)
	-- The VM for the web has frames of two slots. Not every LuaJIT which could run lde does.
	return bit.band(bytecode:byte(5), FLAG_FR2) ~= 0 and bytecode or code
end

---@param symbols table<string, string>
---@param names table<string, true>
---@return { name: string, signature: string }[]
local function selectSymbols(symbols, names)
	---@type { name: string, signature: string }[]
	const selected = {}
	for name, signature in pairs(symbols) do
		if names[name] and name ~= "main" and not signature:find("?", 1, true) then
			selected[#selected + 1] = { name = name, signature = signature }
		end
	end
	table.sort(selected, |a, b| -> a.name < b.name)
	return selected
end

--- What the FFI can find: the C library, WebGPU and the web host from the dist,
--- and the native libraries of the app.
---@param dist string
---@param staticLink sea.StaticLink
---@param names table<string, true>
---@return sea.web.Library[]
local function collectLibraries(dist, staticLink, names)
	---@type table<string, table<string, string>>
	const byName = {}
	---@type string[]
	const order = {}
	---@param library string
	---@return table<string, string>
	local function symbolsOf(library)
		local symbols = byName[library]
		if not symbols then
			symbols = {}
			byName[library] = symbols
			order[#order + 1] = library
		end
		return symbols
	end

	-- The app's own libraries come first, so they can replace functions of the C library.
	for _, artifact in ipairs(staticLink.artifacts) do
		const library = (artifact.name:match("[^.]+$") or artifact.name):gsub("^lib", "")
		const symbols = symbolsOf(library)
		for name, signature in pairs(wasm.symbols(readFile(assert(artifact.path)))) do symbols[name] = signature end
	end
	for line in readFile(path.join(dist, "symbols.txt")):gmatch("[^\r\n]+") do
		const library, name, signature = line:match("^(%S+) (%S+) (%S+)$")
		if library and name and signature then symbolsOf(library)[name] = signature end
	end

	---@type sea.web.Library[]
	const libraries = {}
	for _, name in ipairs(order) do
		libraries[#libraries + 1] = { name = name, symbols = selectSymbols(assert(byName[name]), names) }
	end
	return libraries
end

const C_TYPES = { v = "void", i = "int", l = "long long", f = "float", d = "double" }
const TYPE_BITS = { i = 0, l = 1, f = 2, d = 3 }

--- A signature as the number the VM compares: two bits per argument after a
--- leading one, then three bits for the result.
---@param signature string
---@return string literal
local function encodeSignature(signature)
	local value = 1ULL
	for letter in signature:sub(3, -2):gmatch(".") do value = value * 4 + assert(TYPE_BITS[letter]) end
	const result = signature:sub(1, 1)
	return tostring(value * 8 + (result == "v" and 0 or assert(TYPE_BITS[result]) + 1))
end

---@param signature string
---@return string
local function parameterList(signature)
	---@type string[]
	const types = {}
	for letter in signature:sub(3, -2):gmatch(".") do types[#types + 1] = C_TYPES[letter] end
	return #types > 0 and table.concat(types, ", ") or "void"
end

--- C source of the symbol table, and of the list of Lua modules written in C.
---@param libraries sea.web.Library[]
---@param artifacts sea.emit.Artifact[]
---@return string
function web.emitSymbols(libraries, artifacts)
	---@type string[]
	const out = {
		'#include "lj_ccall_wasm.h"',
		'#pragma clang diagnostic ignored "-Wincompatible-library-redeclaration"',
	}
	---@param format string
	local function put(format, ...) out[#out + 1] = format:format(...) end

	---@type table<string, integer>, string[], table<string, true>
	local signatureIndex, signatures, declared = {}, {}, {}
	for index, library in ipairs(libraries) do
		if #library.symbols > 0 then
			for _, symbol in ipairs(library.symbols) do
				const signature = symbol.signature
				if signature ~= "data" and not signatureIndex[signature] then
					signatures[#signatures + 1] = signature
					signatureIndex[signature] = #signatures
				end
				if not declared[symbol.name] then
					declared[symbol.name] = true
					if signature == "data" then
						put("extern char %s[];", symbol.name)
					else
						put("extern %s %s(%s);", C_TYPES[signature:sub(1, 1)], symbol.name, parameterList(signature))
					end
				end
			end
			put("static const char name%d[] =", index)
			for _, symbol in ipairs(library.symbols) do put('  "%s\\0"', symbol.name) end
			put(";\nstatic void *const sym%d[] = {", index)
			for _, symbol in ipairs(library.symbols) do put("  (void *)%s,", symbol.name) end
			put("};\nstatic const uint16_t sig%d[] = {", index)
			for _, symbol in ipairs(library.symbols) do put("  %d,", signatureIndex[symbol.signature] or 0) end
			put("};")
		end
	end

	put("const WasmLib lj_wasm_lib[] = {")
	for index, library in ipairs(libraries) do
		if #library.symbols > 0 then
			put('  { "%s", name%d, sym%d, sig%d, %d },', library.name, index, index, index, #library.symbols)
		else
			put('  { "%s", 0, 0, 0, 0 },', library.name)
		end
	end
	put("  { 0, 0, 0, 0, 0 }\n};\nconst WasmSig lj_wasm_symsig[] = {\n  0,")
	for _, signature in ipairs(signatures) do put("  %s,", encodeSignature(signature)) end
	-- Functions are called through small modules made at run time, so there are no thunks.
	put("};\nstatic const WasmSigEntry sigs[] = { { 0, 0, 0, 0 } };")
	put("const WasmSigTab lj_wasm_sigtab = { 0ULL, 1, 0, sigs, 0, 0 };")

	for _, artifact in ipairs(artifacts) do
		if artifact.module then put("extern int %s(void *);", artifact.module) end
	end
	put("const struct { const char *name; int (*func)(void *); } web_modules[] = {")  -- As luaL_Reg.
	for _, artifact in ipairs(artifacts) do
		if artifact.module then put('  { "%s", %s },', artifact.name, artifact.module) end
	end
	put("  { 0, 0 }\n};")

	return table.concat(out, "\n") .. "\n"
end

--- Libraries which are part of the C library, or which clang adds by itself.
const SYSTEM_LIBRARIES = {
	["-lm"] = true, ["-lc"] = true, ["-ldl"] = true, ["-lrt"] = true, ["-lpthread"] = true, ["-pthread"] = true,
	["-lstdc++"] = true, ["-lc++"] = true, ["-lc++abi"] = true, ["-lsupc++"] = true, ["-lunwind"] = true, ["-lgcc_s"] = true, ["-static"] = true,
}

---@param staging string
---@param dist string
---@param compiler string
---@param staticLink sea.StaticLink
---@param names table<string, true>
---@param output string
local function link(staging, dist, compiler, staticLink, names, output)
	const source, object = path.join(staging, "symbols.c"), path.join(staging, "symbols.o")
	fs.write(source, web.emitSymbols(collectLibraries(dist, staticLink, names), staticLink.artifacts))

	---@param program string
	---@param args string[]
	---@param cwd string?
	local function run(program, args, cwd)
		const code, stdout, stderr = process.exec(program, args, { cwd = cwd })
		if code ~= 0 then
			error("web app compilation failed: " .. (stderr or "") .. (stdout or ""), 0)
		end
	end
	run(compiler, { "--config=" .. path.join(dist, "clang.cfg"), "-O2", "-w", "-fno-builtin",
		"-I" .. path.join(dist, "include"), "-c", source, "-o", object })

	const args = { "-o", output, object }
	for _, native in ipairs(staticLink.objects) do args[#args + 1] = native end
	for _, lib in ipairs(staticLink.libs) do
		if not SYSTEM_LIBRARIES[lib] then args[#args + 1] = lib end
	end
	for arg in readFile(path.join(dist, "link.txt")):gmatch("[^\r\n]+") do args[#args + 1] = arg end
	run(web.getLinker(compiler), args, dist)
end

--- Path of a module in the app's directory, where `require` finds it.
---@param module sea.web.Module
---@return string
local function modulePath(module)
	const base = module.name:gsub("%.", "/")
	-- X/init.lua is found as "X" and as "X.init".
	return module.aliases and #module.aliases > 0 and base .. "/init.lua" or base .. ".lua"
end

---@param files table<string, string>
---@param dir string
---@param name string
local function addFiles(files, dir, name)
	const source = path.join(dir, name)
	if not fs.exists(source) then error("web: file not found: " .. source, 0) end
	if not fs.isdir(source) then
		files[(name:gsub("\\", "/"):gsub("^%./", ""))] = readFile(source)
		return
	end
	for entry in fs.readdir(source) do
		if entry.name:sub(1, 1) ~= "." then addFiles(files, dir, path.join(name, entry.name)) end
	end
end

---@param source { name: string, modules: sea.web.Module[] }
---@param compiler string? # clang for WebAssembly; only needed if there is native code
---@param opts sea.web.Options
---@return string dir
function web.compileWeb(source, compiler, opts)
	const dist = targetModule.getLuajitPath(nil, assert(targetModule.getTarget("web")))
	const runtime = path.join(dist, "web")

	---@type table<string, string>
	const files = {}
	for _, name in ipairs(opts.files) do addFiles(files, opts.dir, name) end
	---@type table<string, string> # Their source
	const modules = {}
	---@type string?
	local main
	---@type string?
	local calledMain
	for _, module in ipairs(source.modules) do
		local file = modulePath(module)
		if module.name == "main" then
			-- The host starts main.lua, so `require("main")` finds that file first.
			file = "main/init.lua"
			calledMain = file
		end
		modules[file] = module.code
		if module.name == source.name then main = file end
	end
	if not main then
		error("Cannot compile: no entry module '" .. source.name .. "' in the bundle (is src/init.lua present?)", 0)
	end
	-- A tail call: with `require` in between, the app could not wait for the next frame.
	modules["main.lua"] = (calledMain and main ~= calledMain
			and ("if ... == \"main\" then return assert(loadfile(%q))(...) end\n"):format(calledMain) or "")
		.. ("local run, err = loadfile(%q)\nif not run then error(err, 0) end\nreturn run()\n"):format(main)
	-- Modules of the host. They are files of the app like all others.
	for _, name in ipairs({ "web.lua", "webgpu.lua" }) do
		modules[name] = readFile(path.join(runtime, name))
	end
	const names = collectNames(modules)
	for file, code in pairs(modules) do files[file] = web.compileModule(code, file) end

	const token = uniqueSuffix()
	const appDir = path.join(env.tmpdir(), "lde-web-" .. token)
	const staging = appDir .. "-build"
	fs.mkdirAll(appDir)
	fs.mkdirAll(staging)

	const ok, err = pcall(function()
		const output = path.join(appDir, "app.wasm")
		if #opts.staticLink.objects > 0 then
			link(staging, dist, assert(compiler), opts.staticLink, names, output)
		else
			fs.copy(path.join(runtime, "app.wasm"), output)
		end
		fs.copy(path.join(runtime, "app.js"), path.join(appDir, "app.js"))

		const title = opts.title:gsub("&", "&amp;"):gsub("<", "&lt;")
		const page = readFile(path.join(runtime, "index.html")):gsub("@TITLE@", (title:gsub("%%", "%%%%")))
		fs.write(path.join(appDir, "index.html"), page)

		const bundle = path.join(staging, "bundle.tar.gz")
		const saved, saveErr = Archive().new(files):save(bundle)
		if not saved then error("could not write the app's files: " .. tostring(saveErr), 0) end
		fs.move(bundle, path.join(appDir, "app.bundle"))
	end)
	fs.rmdir(staging)
	if not ok then
		fs.rmdir(appDir)
		error(err, 0)
	end
	return appDir
end

return web

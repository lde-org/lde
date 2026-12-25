const test = require("lde-test")

const features = require("lde-core.package.features")
const sea = require("sea")
const wasm = require("sea.wasm")
const web = require("sea.web")

--- A section or subsection: its number, its size and its content.
---@param id integer
---@param content string
local function section(id, content)
	return string.char(id, #content) .. content
end

---@param name string
local function name(name)
	return string.char(#name) .. name
end

--- An object file with an imported function, two functions and a variable.
local function objectFile()
	const DEFINED, LOCAL, HIDDEN, UNDEFINED = "\0", "\2", "\4", "\16"
	const symbols = "\6"
		.. "\0" .. UNDEFINED .. "\0" -- The imported function, without a name.
		.. "\0" .. DEFINED .. "\1" .. name("add")
		.. "\0" .. HIDDEN .. "\2" .. name("internal")
		.. "\1" .. DEFINED .. name("counter") .. "\0\0\4"
		.. "\1" .. LOCAL .. name("private") .. "\0\0\4"
		.. "\1" .. UNDEFINED .. name("elsewhere")
	return "\0asm\1\0\0\0"
		.. section(1, "\2" .. "\96\0\0" .. "\96\2\126\124\1\127") -- () and (i64, f64) -> i32
		.. section(2, "\1" .. name("env") .. name("imported") .. "\0\0")
		.. section(3, "\2\1\0")
		.. section(0, name("linking") .. "\2" .. section(8, symbols))
end

test.it("wasm: reads the signatures of the symbols an object exports", function()
	const symbols = wasm.symbols(objectFile())
	test.equal(symbols.add, "i(ld)")
	test.equal(symbols.counter, "data")
	test.equal(symbols.internal, nil)
	test.equal(symbols.private, nil)
	test.equal(symbols.elsewhere, nil)
	test.equal(symbols.imported, nil)
end)

test.it("wasm: a truncated object is an error", function()
	test.equal(pcall(wasm.symbols, objectFile():sub(1, 30)), false)
end)

test.it("web: the symbol table declares a function once and encodes its signature", function()
	const source = web.emitSymbols({
		{ name = "one", symbols = { { name = "add", signature = "i(ld)" }, { name = "counter", signature = "data" } } },
		{ name = "two", symbols = { { name = "add", signature = "i(ld)" } } },
	}, { { name = "app.native", module = "luaopen_app_native", symbols = {} } })

	const _, declarations = source:gsub("extern int add%(long long, double%);", "")
	test.equal(declarations, 1)
	test.includes(source, "extern char counter[];", source)
	-- 1, then 01 and 11 for the arguments, then 1 for an i32.
	test.includes(source, "\n  185ULL,\n", source)
	test.includes(source, '{ "app.native", luaopen_app_native },', source)
end)

test.it("web: a module is shipped compiled, with its lines and its name as a file", function()
	const bytecode = web.compileModule("local x = ...\n\nerror('at ' .. x)", "app/init.lua")
	test.equal(bytecode:sub(1, 3), "\27LJ")
	const chunk = assert(loadstring(bytecode))
	test.equal(debug.getinfo(chunk, "S").source, "@./app/init.lua")
	const ok, err = pcall(chunk, "work")
	test.equal(ok, false)
	test.equal(err, "./app/init.lua:3: at work")
end)

test.it("web: the target turns on the web flag and no other platform", function()
	features.setTarget(assert(sea.getTarget("web")))
	const flags = features.platformFlags({ linux = {}, unix = {}, web = {} })
	features.setTarget(nil)
	test.equal(#flags, 1)
	test.equal(flags[1], "web")
end)

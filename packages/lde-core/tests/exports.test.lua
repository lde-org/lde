const test = require("lde-test")
const exports = require("lde-core.compile.exports")

---@param source string
---@return string
local function errorOf(source)
	const changed, err = exports.process(source, "a.lua")
	test.equal(changed, nil)
	return tostring(err)
end

test.it("a function registers itself after its own end, on the same line", function()
	const source = table.concat({
		'---@export "C" add_numbers fn(a: i32, b: f64): f64',
		"local function add(a, b)",
		"	local text = 'end' -- end",
		"	--[[ end ]] local long = [==[ end ]==]",
		"	for i = 1, 2 do if a then repeat until true end end",
		"	return a + (function() return b end)()",
		"end",
		'---@export "C" fn(s: const char*)',
		"-- another comment",
		"local function hello(s) end return add",
	}, "\n")
	const changed, found = exports.process(source:gsub("const char%*", "string"), "a.lua")
	if type(found) == "string" then error(found, 0) end
	test.equal(#found, 2)
	test.match(assert(found[1]), { name = "add_numbers", params = { "i32", "f64" }, ret = "f64" })
	test.match(assert(found[2]), { name = "hello", ret = "void" })
	const lines = {} ---@type string[]
	for line in ((changed or "") .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = line end
	test.equal(lines[7], 'end debug.getregistry()["lde.exports"]["add_numbers"] = add')
	test.includes(lines[10] or "", 'end debug.getregistry()["lde.exports"]["hello"] = hello return add')
	test.equal(#lines, 10)
end)

test.it("a source without annotations stays as it is", function()
	const source = "local text = '---@export' -- not ---@export\nlocal x = [[\n---@export \"C\" fn()\n]]"
	test.equal((exports.process(source, "a.lua")), source)
end)

test.it("says in which line a mistake is", function()
	const cases = {
		['\n---@export "C" fn(a: table)\nlocal function f(a) end'] = "a.lua:2: unsupported type 'table'",
		['---@export "C" fn(): thing\nlocal function f() end'] = "unsupported return type 'thing'",
		['---@export "C" fn(a: i32)\nlocal function f() end'] = "takes 0 parameters but its ---@export declares 1",
		['---@export "C" fn(a)\nlocal function f(a) end'] = "invalid parameter 'a'",
		['---@export "C" fn(a: i32)\nlocal function f(...) end'] = "cannot be variadic",
		['---@export "C" fn()\nlocal x = 1'] = "must be directly followed by",
		['---@export "C" fn()'] = "must be directly followed by",
		['---@export "C" lua_x fn()\nlocal function f() end'] = "reserved prefix 'lua_'",
		['---@export "C" fn()\nlocal function luaopen_ffi() end'] = "already defined by LuaJIT",
		['---@export fn()\nlocal function f() end'] = "expected `---@export",
		['---@export "C" fn()\nlocal function f() if x then end'] = "could not find the end",
	}
	for source, message in pairs(cases) do test.includes(errorOf(source), message) end
end)

test.it("annotations of Teal go back to their lines", function()
	const teal = '---@export "C" fn(a: i32): i32\nlocal function f(a: number): number return a end'
	test.equal((exports.transplant("\nlocal function f(a) return a end", teal, "a.tl")),
		'---@export "C" fn(a: i32): i32\nlocal function f(a) return a end')
	const _, err = exports.transplant("local generated = 1\nlocal function f(a) end", teal, "a.tl")
	test.includes(err or "", "a.tl:1: tl generated code")
end)

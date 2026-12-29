--- Compiles Teal, which is Lua with types. The compiler is a Lua file of the rock `tl`. It runs in a Lua
--- state of its own, which is made by the first file and then kept.
const fs = require("fs")
const path = require("path")
const util = require("util")

const errors = require("lde-core.base.error")

-- `isSource` is asked at every start, and few projects have Teal.
const getArchive = util.lazy(|| -> require("lde-core.fetch.archive"))
const getRocks = util.lazy(|| -> require("lde-core.fetch.rocks"))
const getSrcRock = util.lazy(|| -> require("lde-core.fetch.src-rock"))

const teal = {}

--- A new environment for each file: with an old one tl answers with what it has seen before.
const COMPILE = [[
	local source, filename = ...
	local tl = require("tl")
	local env = tl.init_env(false, false, "5.1")
	local result = tl.process_string(source, false, env, filename)
	if not result.ast or #result.syntax_errors > 0 then
		local messages = {}
		for _, e in ipairs(result.syntax_errors or {}) do
			messages[#messages + 1] = ("%s:%d:%d: %s"):format(e.filename or filename, e.y, e.x, e.msg)
		end
		return { err = table.concat(messages, "\n") }
	end
	return { code = tl.generate(result.ast, "5.1") }
]]

local compile ---@type lua.Chunk?

---@return string dir # Where tl.lua is.
local function fetchCompiler()
	const url, arch, err = getRocks().resolveSource("tl")
	if not url or arch ~= "src" then errors.raise("Failed to find the Teal compiler: " .. (err or "it has no source")) end
	const dir, _, sourceError = getSrcRock().materialize((getArchive().getOrInitArchive(url)))
	if not dir then errors.raise("Failed to unpack the Teal compiler: " .. (sourceError or "unknown error")) end
	return dir
end

--- Downloads the compiler, if this was not done yet.
---@return lua.Chunk
function teal.ensure()
	if compile then return compile end
	const dir = fetchCompiler()
	const state = require("lua-sys"):lde():new()
	const guest = (state:globals() --[[@as { package: { path: string, cpath: string } }]]).package
	guest.path, guest.cpath = path.join(dir, "?.lua"), ""
	compile = state:load(COMPILE, "@lde-teal")
	return compile
end

--- Whether it has code: files named .d.tl only have types.
---@param file string
---@return boolean
function teal.isSource(file)
	return file:sub(-3) == ".tl" and file:sub(-5) ~= ".d.tl"
end

---@param dir string
---@return boolean
function teal.hasSource(dir)
	if not fs.isdir(dir) then return false end
	for file in fs.scan(dir, "**/*.tl") do
		if teal.isSource(file) then return true end
	end
	return false
end

---@param file string
---@return string? code
---@return string? err
function teal.compileFile(file)
	const source = fs.read(file)
	if not source then return nil, "Failed to read " .. file end
	const chunk = teal.ensure()
	const isDone, result = pcall(chunk.eval, chunk, source, file)
	if not isDone then return nil, tostring(result) end
	const answer = result --[[@as { code: string?, err: string? }]]
	return answer.code, answer.err
end

--- Copies a directory. Each .tl file gets the .lua made of it beside it: the types of the .tl are needed by
--- whoever checks code that uses it.
---@param from string
---@param to string
function teal.compileDir(from, to)
	for file in fs.scan(from, "**") do
		const source, target = path.join(from, file), path.join(to, file)
		if not fs.isdir(source) then
			fs.mkdirAll(path.dirname(target))
			fs.copy(source, target)
			if teal.isSource(file) then
				const code, err = teal.compileFile(source)
				if not code then errors.raise("Failed to compile " .. source .. ":\n" .. (err or "unknown error")) end
				fs.write((target:gsub("%.tl$", ".lua")), code)
			end
		end
	end
end

return teal

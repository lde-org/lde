--- What a build script needs from outside of where it is locked in. It asks for that while it runs and is halted until
--- there is an answer, which may take as long as the user thinks about it. So nothing has to guess what a script is
--- going to do.
const env = require("env")

const errors = require("lde-core.base.error")
const confinement = require("lde-core.build.confinement")
const head = require("lde-core.build.head")
const permission = require("lde-core.build.permission")
const toolchain = require("lde-core.native.toolchain")
const util = require("util")

--- "cc", "sh" and "lua" to be allowed to do that, "make" for the program, "env:" with the name of a variable, "commit", and
--- "luajit" and "wasm" for what the compiler needs of them.
---@alias lde.build.Need string

---@class lde.build.Broker
---@field answer fun(need: lde.build.Need): string? # Raises an error if the user does not allow it.
---@field variables table<string, string | false> # All it has asked for. false for those which are not set.
---@field usesCompiler fun(): boolean
---@field files string[] # Which it depends on without having read them.
---@field getRefusal fun(): string? # Why it was not allowed to do something. The script may have caught the error.

--- What to tell the user.
const WHAT = { sh = "run shell commands", make = "run make", lua = "run a Lua program of its own" } ---@type table<string, string>

const broker = {}

---@param package lde.Package
---@param isConfined boolean # Whether what the script starts is locked in.
---@return lde.build.Broker
function broker.new(package, isConfined)
	const variables = {} ---@type table<string, string | false>
	const files = {} ---@type string[]
	local hasCompiled = false
	const getLuajitDir = util.lazy(|| -> require("lde-core.native.builder").getLuajitDir(toolchain.getTarget(), toolchain.getCCBin()))
	const getMake = util.lazy(|| -> require("lde-core.native.make")())
	const getWasm = util.lazy(|| -> require("lde-core.native.wasmcc").ensure())

	---@param name string
	---@return string?
	local function getVariable(name)
		const value = env.var(name)
		variables[name] = value or false
		if name == "CC" then return toolchain.getCCCommand() end
		if value and not confinement.isHarmless(name) then permission.require(package, "env:" .. name, isConfined) end
		return value
	end

	---@param need lde.build.Need
	---@return string?
	local function answer(need)
		const name = need:match("^env:(.*)$")
		if name then return getVariable(name) end
		if need == "commit" then
			for _, file in ipairs(head.files(package:getDir())) do files[#files + 1] = file end
			const repository = require("lde-core.fetch.git-repository").openEnclosingRepo(package:getDir())
			return repository and repository:revparse("HEAD") or nil
		end
		permission.require(package, "run", isConfined, WHAT[need] or "run the C compiler")
		if need == "make" then return getMake() end
		hasCompiled = true
		if need == "cc" then variables.CC = env.var("CC") or false end
		if need == "luajit" then return getLuajitDir() end
		return need == "wasm" and getWasm() or nil
	end
	local refusal ---@type string?
	return {
		variables = variables, files = files, usesCompiler = || -> hasCompiled, getRefusal = || -> refusal,
		answer = function(need)
			const isAnswered, value = pcall(answer, need)
			if isAnswered then return value --[[@as string?]] end
			refusal = errors.message(value)
			error(value, 0)
		end,
	}
end

return broker

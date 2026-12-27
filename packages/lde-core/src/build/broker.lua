--- What a build script needs from outside of where it is locked in. It asks for that while it runs and is halted until
--- there is an answer, which may take as long as the user thinks about it. So nothing has to guess what a script is
--- going to do.
const env = require("env")

const confinement = require("lde-core.build.confinement")
const permission = require("lde-core.build.permission")
const toolchain = require("lde-core.native.toolchain")
const util = require("util")

--- "cc" and "sh" to be allowed to do that, "env:" with the name of a variable, "commit", and "luajit" and "wasm" for what
--- the compiler needs of them.
---@alias lde.build.Need string

---@class lde.build.Broker
---@field answer fun(need: lde.build.Need): string? # Raises an error if the user does not allow it.
---@field variables table<string, string | false> # All it has asked for. false for those which are not set.

const broker = {}

---@param package lde.Package
---@return lde.build.Broker
function broker.new(package)
	const variables = {} ---@type table<string, string | false>
	const getLuajitDir = util.lazy(|| -> require("lde-core.native.builder").getLuajitDir(toolchain.getTarget(), toolchain.getCCBin()))
	const getWasm = util.lazy(|| -> require("lde-core.native.wasmcc").ensure())

	---@param name string
	---@return string?
	local function getVariable(name)
		if name == "CC" then return toolchain.getCCCommand() end
		const value = env.var(name)
		variables[name] = value or false
		if value and not confinement.isHarmless(name) then permission.require(package, { "env:" .. name }) end
		return value
	end

	---@param need lde.build.Need
	---@return string?
	local function answer(need)
		const name = need:match("^env:(.*)$")
		if name then return getVariable(name) end
		if need == "commit" then
			const repository = require("lde-core.fetch.git-repository").openEnclosingRepo(package:getDir())
			return repository and repository:revparse("HEAD") or nil
		end
		permission.require(package, { need == "sh" and "sh" or "cc" })
		if need == "luajit" then return getLuajitDir() end
		return need == "wasm" and getWasm() or nil
	end
	return { answer = answer, variables = variables }
end

return broker

--- Which C compiler builds rocks. On Linux, LuaRocks takes gcc, and some have code that no other one accepts.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")

const ownCompiler = require("lde-core.native.own-compiler")
const toolchain = require("lde-core.native.toolchain")

const hasGcc = util.lazy(function()
	for dir in (env.var("PATH") or ""):gmatch("[^:]+") do
		if fs.isfile(path.join(dir, "gcc")) then return true end
	end
	return false
end)

---@return string
return function()
	const isFree = jit.os == "Linux" and not toolchain.getTarget() and not ownCompiler.find()
	return isFree and hasGcc() and "gcc" or toolchain.getCCBin()
end

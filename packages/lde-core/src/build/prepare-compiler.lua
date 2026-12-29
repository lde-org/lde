--- A new Windows machine has no C compiler. It has to be there before a build is prepared, as the build is locked in with
--- what is there then.
const fs = require("fs")

const compiler = require("lde-core.native.compiler")
const target = require("lde-core.base.target")

--- What a build.lua says if it surely needs one, and if it may, for example with CMake. `"a.sh"` is not a call.
const SURELY, MAYBE = { "cc", "make", "gccBin" }, { "sh", "lua" }

---@param text string
---@param names string[]
---@return boolean
local function usesAny(text, names)
	for _, name in ipairs(names) do
		if text:find(":" .. name .. "%s*[%({\"'%[]") or text:find("build%." .. name .. "%f[^%w_]") then return true end
	end
	return false
end

---@param package lde.Package
return function(package)
	-- That one gets a compiler of its own when it is needed.
	if target.get()?.kind == "web" then return end
	if package.rock then
		if package.rock:needsCompiler() then compiler.ensure() end
		return
	end
	const script = fs.read(package:getBuildScriptPath())
	if not script then return end
	if usesAny(script, SURELY) then return compiler.ensure() end
	-- It is a large download, and without a network the script may do without it.
	if usesAny(script, MAYBE) then pcall(compiler.ensure) end
end

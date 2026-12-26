--- The Lua code of a package, for the program that is made of it.
const errors = require("lde-core.base.error")
const modules = require("lde-core.bundle.modules")

---@class lde.compile.Program
---@field name string # Of the module that runs.
---@field modules { name: string, code: string, aliases: string[] }[]

--- The modules one by one, so that a program only loads those which it uses.
---@param package lde.Package
---@param isSource boolean # Instead of bytecode.
---@param transform lde.bundle.transform?
---@return lde.compile.Program
return function(package, isSource, transform)
	const main = modules.getMain(package)
	const list = {} ---@type { name: string, code: string, aliases: string[] }[]
	local hasMain = false
	for index, module in ipairs(modules.collect(package, { transform = transform })) do
		-- Also for source: a mistake shall be found now, and not when the program runs.
		const bytecode = modules.compile(module)
		list[index] = { name = module.name, code = isSource and module.source or bytecode, aliases = module.aliases }
		hasMain = hasMain or module.name == main
	end
	if not hasMain then
		errors.raise("Cannot compile: no entry module '" .. main .. "' in the bundle (is src/"
			.. (package:readConfig().bin or "init.lua") .. " present?)")
	end
	return { name = main, modules = list }
end

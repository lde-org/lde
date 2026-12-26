--- A library with functions for C, which are Lua functions with an `---@export`.
const fs = require("fs")

const builder = require("lde-core.native.builder")
const errors = require("lde-core.base.error")
const exports = require("lde-core.compile.exports")
const makeProgram = require("lde-core.compile.program")
const native = require("lde-core.compile.native")
const toolchain = require("lde-core.native.toolchain")

---@param into sea.Export[]
---@return lde.bundle.transform
local function collectExports(into)
	const origins = {} ---@type table<string, string>
	return function(source, file)
		-- Teal removes the comments, but its source is beside the Lua file.
		const tealFile = file:gsub("%.lua$", ".tl")
		const teal = fs.read(tealFile)
		if teal then
			const restored, err = exports.transplant(source, teal, tealFile)
			if not restored then errors.raise(err) end
			source, file = restored, tealFile
		end
		const changed, found = exports.process(source, file)
		if not changed or type(found) == "string" then errors.raise(tostring(found)) end
		for _, export in ipairs(found) do
			const other = origins[export.name]
			if other then errors.raise("export '" .. export.name .. "' is declared twice: in " .. other .. " and " .. file) end
			origins[export.name] = file
			into[#into + 1] = export
		end
		return changed
	end
end

---@type lde.compile.Kind
const shared = {
	label = "sea compile",
	compile = function(job)
		const found = {} ---@type sea.Export[]
		const program = makeProgram(job.package, false, collectExports(found))
		if #found == 0 then
			errors.raise('Cannot compile a shared library: no `---@export "C"` annotations found in ' .. job.package:getName())
		end
		return builder.get():compileShared({
			name = program.name, modules = program.modules, exports = found,
			-- They need the LuaJIT of this library, and not one which the program that loads it may have.
			libraries = native.embed(job.package, job.target).libraries,
			target = job.target?.name, compiler = toolchain.getCCBin(),
		})
	end,
}

return shared

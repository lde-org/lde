const builder = require("lde-core.native.builder")
const makeProgram = require("lde-core.compile.program")
const native = require("lde-core.compile.native")
const toolchain = require("lde-core.native.toolchain")

---@type lde.compile.Kind
const executable = {
	label = "sea compile",
	compile = function(job)
		const program = makeProgram(job.package, false)
		const code = native.link(job.package, job.target, "it is embedded and extracted at runtime")
		return builder.get():compile({
			name = program.name, modules = program.modules, libraries = code.libraries, link = code.link,
			target = job.target?.name, compiler = toolchain.getCCBin(),
		})
	end,
}

return executable

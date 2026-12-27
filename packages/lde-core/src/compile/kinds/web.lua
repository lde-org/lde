const path = require("path")

const builder = require("lde-core.native.builder")
const console = require("lde-core.base.console")
const makeProgram = require("lde-core.compile.program")
const native = require("lde-core.compile.native")
const page = require("lde-core.compile.web.page")
const toolchain = require("lde-core.native.toolchain")

--- Elsewhere the loader says this. In a browser the module would just not be there.
---@param artifacts sea.Artifact[]
local function warnAboutOpeners(artifacts)
	for _, artifact in ipairs(artifacts) do
		for _, symbol in ipairs(artifact.module and {} or artifact.symbols) do
			if symbol.name:find("^luaopen_") then
				console.warning(("'%s' has the function %s, but require(\"%s\") needs it to be named luaopen_%s"):format(
					path.basename(assert(artifact.path)), symbol.name, artifact.name, (artifact.name:gsub("^[^-]*%-", ""):gsub("[%.-]", "_"))))
			end
		end
	end
end

---@param program lde.compile.Program
local function warnAboutModules(program)
	for _, module in ipairs(program.modules) do
		if module.name == "web" or module.name == "webgpu" then
			console.warning(("The module '%s' of this app is not used: require(\"%s\") is the one of the web host"):format(
				module.name, module.name))
		end
	end
end

---@type lde.compile.Kind
const web = {
	label = "web app",
	compile = function(job)
		const package, config = job.package, job.package:readConfig()
		const program = makeProgram(package, true)
		warnAboutModules(program)
		const link = native.link(package, job.target).link
		warnAboutOpeners(link.artifacts)

		const hasNative = #link.objects > 0
		if hasNative then require("lde-core.native.wasmcc").ensure() end
		const title, dir = config.web?.title or package:getName(), package:getDir()
		const app, err = builder.get():compileWeb({
			name = program.name, modules = program.modules, title = title, dir = dir, files = config.web?.files,
			link = link, compiler = hasNative and toolchain.getCCBin() or nil,
		})
		if not app then return nil, err end
		page.write(app, { dir = dir, title = title, description = config.description }, config.web or {}, job.isServed)
		return app
	end,
}

return web

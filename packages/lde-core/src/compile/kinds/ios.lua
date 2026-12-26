const path = require("path")

const builder = require("lde-core.native.builder")
const bundle = require("lde-core.bundle")
const native = require("lde-core.compile.native")
const toolchain = require("lde-core.native.toolchain")

---@type lde.compile.Kind
const ios = {
	label = "ios app",
	compile = function(job)
		const manifest = job.package:readConfig()
		const config = manifest.ios or {}
		return builder.get():compileIos({
			name = job.package:getName(),
			source = bundle.make(job.package, false, {}),
			target = assert(job.target).name, compiler = toolchain.getCCBin(),
			bundleId = config.bundleId or "", displayName = config.displayName,
			version = config.version or manifest.version, build = config.build,
			icon = config.icon and path.join(job.package:getDir(), config.icon), plist = config.plist,
			link = native.link(job.package, job.target).link,
		})
	end,
}

return ios

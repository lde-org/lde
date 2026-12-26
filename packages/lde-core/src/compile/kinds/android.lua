const path = require("path")

const builder = require("lde-core.native.builder")
const bundle = require("lde-core.bundle")
const native = require("lde-core.compile.native")

---@type lde.compile.Kind
const android = {
	label = "android apk",
	compile = function(job)
		const name, dir, manifest = job.package:getName(), job.package:getDir(), job.package:readConfig()
		const config = manifest.android or {}
		const libraries = {} ---@type string[]
		for index, library in ipairs(config.libs or {}) do libraries[index] = path.join(dir, library) end
		const code = native.link(job.package, job.target, "it is shipped in the APK and loaded at runtime")
		return builder.get():compileAndroid({
			name = name,
			source = bundle.make(job.package, false, {}),
			target = assert(job.target).name,
			packageName = config.package or "dev.lde." .. name:gsub("[^%w_]", "_"):lower(),
			label = config.label, versionName = manifest.version, versionCode = config.versionCode,
			permissions = config.permissions, icon = config.icon and path.join(dir, config.icon), fullscreen = config.fullscreen,
			extraLibraries = libraries, dex = config.dex and path.join(dir, config.dex),
			services = config.services, providers = config.providers,
			libraries = code.libraries, link = code.link,
		})
	end,
}

return android

--- The one `sea.Builder` of lde, which makes executables, libraries and apps. This is where lde's own settings are
--- given to it: the environment variables, where LuaJIT builds are kept, and how warnings and downloads look.
const env = require("env")
const path = require("path")
const sea = require("sea")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const progress = require("lde-core.base.progress")
const dirs = require("lde-core.home.dirs")
const ownCompiler = require("lde-core.native.own-compiler")

const M = {}

--- How long a build of LuaJIT is used without asking for a newer one, in seconds.
const LUAJIT_MAX_AGE = 7 * 24 * 60 * 60

--- What a person sets for an option of sea, by the name which sea's messages use for it.
--- `others` are the names which Android's own tools use.
---@type { option: string, variable: string, others: string[]? }[]
const VARIABLES = {
	{ option = "android.ndk", variable = "LDE_ANDROID_NDK", others = { "ANDROID_NDK_HOME", "ANDROID_NDK_ROOT" } },
	{ option = "android.sdk", variable = "LDE_ANDROID_SDK", others = { "ANDROID_HOME", "ANDROID_SDK_ROOT" } },
	{ option = "android.compiler", variable = "LDE_ANDROID_CC" },
	{ option = "android.glue", variable = "LDE_ANDROID_GLUE" },
	{ option = "android.jar", variable = "LDE_ANDROID_JAR" },
	{ option = "android.cflags", variable = "LDE_ANDROID_CFLAGS" },
	{ option = "android.ldflags", variable = "LDE_ANDROID_LDFLAGS" },
	{ option = "android.package", variable = "LDE_ANDROID_PACKAGE" },
	{ option = "android.versionCode", variable = "LDE_ANDROID_VERSION_CODE" },
	{ option = "android.keystore", variable = "LDE_ANDROID_KEYSTORE" },
	{ option = "android.keystorePassword", variable = "LDE_ANDROID_KEYSTORE_PASSWORD" },
	{ option = "android.keyPassword", variable = "LDE_ANDROID_KEY_PASSWORD" },
	{ option = "android.keyAlias", variable = "LDE_ANDROID_KEY_ALIAS" },
	{ option = "android.aapt2", variable = "LDE_AAPT2" },
	{ option = "android.apksigner", variable = "LDE_APKSIGNER" },
	{ option = "android.bundletool", variable = "LDE_BUNDLETOOL" },
	{ option = "android.jarsigner", variable = "LDE_JARSIGNER" },
	{ option = "android.keytool", variable = "LDE_KEYTOOL" },
	{ option = "android.zip", variable = "LDE_ZIP" },
	{ option = "android.zipalign", variable = "LDE_ZIPALIGN" },
	{ option = "ios.signIdentity", variable = "LDE_IOS_SIGN_IDENTITY" },
	{ option = "ios.provisioningProfile", variable = "LDE_IOS_PROVISIONING_PROFILE" },
}

--- What the programs which lde makes have always shown, and given to their code.
const NAMES = {
	label = "lde",
	logSubsystem = "dev.lde",
	exportsKey = "lde.exports",
	preloadGlobal = "LDE_PRELOAD_ONLY",
	androidAppGlobal = "LDE_ANDROID_APP",
	androidLibraryDirGlobal = "LDE_ANDROID_LIBDIR",
}

--- What to set in lde for the options which a message of sea names.
---@param message string
---@return string?
function M.getHint(message)
	if message:find("`bundleId`", 1, true) then
		return 'set "ios": { "bundleId": "dev.example.app" } in lde.json'
	end
	if message:find("`compiler`", 1, true) then
		return "set the compiler for a target with CC_<target>, like CC_freebsd_x86_64"
	end
	---@type string[]
	const variables = {}
	for _, entry in ipairs(VARIABLES) do
		if message:find("`" .. entry.option .. "`", 1, true) then variables[#variables + 1] = (entry.others or {})[1] or entry.variable end
	end
	if #variables == 0 then return nil end
	return "lde takes " .. (#variables == 1 and "this option" or "these options") .. " from " .. table.concat(variables, ", ")
end

---@param message string
local function showWarning(message)
	console.warning(message)
	const hint = M.getHint(message)
	if hint then console.hint(hint) end
end

local activity ---@type lde.Activity?

---@param download sea.Download
local function showDownload(download)
	if download.state == "started" then
		activity = progress.start("Downloading " .. download.name)
	elseif not activity then
		return
	elseif download.state == "running" then
		activity:update({ done = download.received, total = download.total, isBytes = true })
	else
		activity:finish(download.state == "done" and "Downloaded " .. download.name or nil)
		activity = nil
	end
end

---@param flags string?
---@return string[]?
local function splitFlags(flags)
	if not flags then return nil end
	---@type string[]
	const list = {}
	for flag in flags:gmatch("%S+") do list[#list + 1] = flag end
	return list
end

---@param cacheDir string
---@param set table<string, string> # what the variables are set to, by option
---@return sea.Builder
local function create(cacheDir, set)
	return sea.new({
		cacheDir = cacheDir,
		maxAge = LUAJIT_MAX_AGE,
		compiler = ownCompiler.find(),
		onWarning = showWarning,
		onDownload = showDownload,
		names = NAMES,
		android = {
			ndk = set["android.ndk"],
			sdk = set["android.sdk"],
			compiler = set["android.compiler"],
			glue = set["android.glue"],
			jar = set["android.jar"],
			cflags = splitFlags(set["android.cflags"]),
			ldflags = splitFlags(set["android.ldflags"]),
			package = set["android.package"],
			versionCode = tonumber(set["android.versionCode"]),
			keystore = set["android.keystore"],
			keystorePassword = set["android.keystorePassword"],
			keyPassword = set["android.keyPassword"],
			keyAlias = set["android.keyAlias"],
			aapt2 = set["android.aapt2"],
			apksigner = set["android.apksigner"],
			bundletool = set["android.bundletool"],
			jarsigner = set["android.jarsigner"],
			keytool = set["android.keytool"],
			zip = set["android.zip"],
			zipalign = set["android.zipalign"],
		},
		ios = {
			signIdentity = set["ios.signIdentity"],
			provisioningProfile = set["ios.provisioningProfile"],
		},
	})
end

---@type sea.Builder?
local current
local currentKey = ""

--- The builder for the settings as they are now. It is kept as long as they stay the same, as it remembers what it
--- found out about the compilers.
---@return sea.Builder
function M.get()
	const cacheDir = path.join(dirs.getUserDir(), "luajit")
	---@type table<string, string>, string[]
	const set, key = {}, { cacheDir }
	for index, entry in ipairs(VARIABLES) do
		local value = env.var(entry.variable) or ""
		for _, name in ipairs(entry.others or {}) do value = value ~= "" and value or env.var(name) or "" end
		key[index + 1] = value
		if value ~= "" then set[entry.option] = value end
	end
	const settings = table.concat(key, "\n")
	if not current or settings ~= currentKey then
		current, currentKey = create(cacheDir, set), settings
	end
	return current
end

--- LuaJIT for a target. It is downloaded if it is not there yet.
---@param target sea.Target?
---@param compiler string?
---@return string
function M.getLuajitDir(target, compiler)
	const dir, err = M.get():getLuajitPath(target, compiler)
	if not dir then errors.raise(err) end
	return dir
end

return M

--- Minimal Android APK builder: compile the NativeActivity bootstrap, embed
--- the Lua bundle and package it with aapt2/apksigner, or with bundletool as the App Bundle a store takes.

const uniqueSuffix = require("util.system").uniqueSuffix
local fs = require("fs")
local path = require("path")
local process = require("process")
local env = require("env")
local jit = require("jit")

local targetModule = require("sea.target")
local emit = require("sea.emit")

local android = {}

local SHIM_C_TOP = [==[
#include "android_native_app_glue.h"
#include <jni.h>
#include <android/log.h>
#include <unistd.h>
#include <lua.h>
#include <lauxlib.h>
#include <lualib.h>
#include <string.h>

]==]

local SHIM_C_REST = [==[
extern const unsigned char lde_bundle_start[];
extern const unsigned char lde_bundle_end[];

/* Where the fallback modules are, kept for the states the program makes for itself. */
static char lde_libdir[4096];

/* The program's modules, for a state the program makes for itself -- a worker thread's: the
 * bundle is run in the mode where it registers its modules and stops, so the state's `require`
 * finds what the program's does and its ffi.load finds the APK's native modules. Exported, so a
 * library finds it in the process. */
__attribute__((visibility("default")))
void lde_preload(lua_State* L)
{
	/* The registry lives in the process; re-registering is idempotent. */
	lde_register_all();
	if (lde_register(L) != 0) lua_pop(L, 1);
	if (lde_libdir[0] != '\0') {
		lua_pushstring(L, lde_libdir);
		lua_setglobal(L, "LDE_ANDROID_LIBDIR");
	}
	lua_pushboolean(L, 1);
	lua_setglobal(L, "LDE_PRELOAD_ONLY");
	if (luaL_loadbuffer(L, (const char*)lde_bundle_start,
			(size_t)(lde_bundle_end - lde_bundle_start), "@bundle") != LUA_OK
		|| lua_pcall(L, 0, 0, 0) != LUA_OK) {
		__android_log_write(ANDROID_LOG_ERROR, "lde", lua_tostring(L, -1));
		lua_pop(L, 1);
	}
	lua_pushnil(L);
	lua_setglobal(L, "LDE_PRELOAD_ONLY");
}
/* The directory the package manager installed the APK's native libraries in, from
 * getApplicationInfo().nativeLibraryDir. Native modules are loaded from there. */
static void lde_push_native_library_dir(lua_State* L, struct android_app* app)
{
	JavaVM* vm = app->activity->vm;
	JNIEnv* env = NULL;
	if ((*vm)->AttachCurrentThread(vm, &env, NULL) != JNI_OK) { lua_pushnil(L); return; }

	jobject activity = app->activity->clazz;
	jclass contextClass = (*env)->GetObjectClass(env, activity);
	jmethodID getInfo = (*env)->GetMethodID(env, contextClass, "getApplicationInfo",
		"()Landroid/content/pm/ApplicationInfo;");
	jobject info = getInfo ? (*env)->CallObjectMethod(env, activity, getInfo) : NULL;
	jstring dir = NULL;
	if (info != NULL) {
		jclass infoClass = (*env)->GetObjectClass(env, info);
		jfieldID field = (*env)->GetFieldID(env, infoClass, "nativeLibraryDir", "Ljava/lang/String;");
		if (field != NULL) dir = (jstring)(*env)->GetObjectField(env, info, field);
		(*env)->DeleteLocalRef(env, infoClass);
	}
	if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);

	if (dir != NULL) {
		const char* chars = (*env)->GetStringUTFChars(env, dir, NULL);
		lua_pushstring(L, chars);
		(*env)->ReleaseStringUTFChars(env, dir, chars);
		(*env)->DeleteLocalRef(env, dir);
	} else {
		lua_pushnil(L);
	}
	if (info != NULL) (*env)->DeleteLocalRef(env, info);
	(*env)->DeleteLocalRef(env, contextClass);
}

void android_main(struct android_app* app)
{
	/* ffi.C and modules resolve symbols through the registry, which must exist
	 * before the first lua_State is created. */
	lde_register_all();

	lua_State* L = luaL_newstate();
	if (L == NULL) { ANativeActivity_finish(app->activity); return; }

	luaL_openlibs(L);

	if (lde_register(L) != 0) {
		__android_log_write(ANDROID_LOG_ERROR, "lde", lua_tostring(L, -1));
		lua_pop(L, 1);
	}

	/* Native extensions are extracted beside the bundle by its loader, which
	 * writes relative to the process working directory. Android starts the
	 * process at "/", where an app cannot write; its own data directory is
	 * where the extracted .so files belong. */
	if (app->activity->internalDataPath != NULL) {
		chdir(app->activity->internalDataPath);
	}

	lua_pushlightuserdata(L, app);
	lua_setglobal(L, "LDE_ANDROID_APP");
	lde_push_native_library_dir(L, app);
	if (lua_isstring(L, -1)) {
		strncpy(lde_libdir, lua_tostring(L, -1), sizeof(lde_libdir) - 1);
	}
	lua_setglobal(L, "LDE_ANDROID_LIBDIR");

	if (luaL_loadbuffer(L, (const char*)lde_bundle_start,
			(size_t)(lde_bundle_end - lde_bundle_start), "@bundle") != LUA_OK
		|| lua_pcall(L, 0, 0, 0) != LUA_OK) {
		__android_log_write(ANDROID_LOG_ERROR, "lde", lua_tostring(L, -1));
	}

	/* The program's callbacks are Lua functions, gone with the state: the glue must not call
	 * them while the activity winds down below. */
	app->onAppCmd = NULL;
	app->onInputEvent = NULL;
	lua_close(L);

	/* Lua code may attach this thread to the VM for JNI calls; ART aborts the
	 * process if an attached native thread exits, so detach before returning. */
	JavaVM* vm = app->activity->vm;
	JNIEnv* env = NULL;
	if ((*vm)->GetEnv(vm, (void**)&env, JNI_VERSION_1_6) == JNI_OK) {
		(*vm)->DetachCurrentThread(vm);
	}

	/* Finishing pauses, stops and destroys the activity, and the glue's callbacks for each of
	 * those wait on this thread to take the command: it keeps taking them until the activity is
	 * destroyed. Returning first leaves the activity's main thread waiting forever, and the next
	 * launch is handed that frozen activity. */
	ANativeActivity_finish(app->activity);
	while (!app->destroyRequested) {
		struct android_poll_source* source = NULL;
		int events = 0;
		if (ALooper_pollOnce(-1, NULL, &events, (void**)&source) >= 0 && source != NULL) {
			source->process(app, source);
		}
	}
}
]==]

---@param value string?
---@return string[]
local function split(value)
	local parts = {}
	local text = value or ""
	for part in string.gmatch(text, "%S+") do
		parts[#parts + 1] = part
	end
	return parts
end

---@param bin string
---@param args string[]
---@param opts table?
local function run(bin, args, opts)
	local code, stdout, stderr = process.exec(bin, args, opts or {})
	if code ~= 0 then
		-- jarsigner says what went wrong on stdout.
		const said = stderr ~= nil and stderr:find("%S") and stderr or stdout or ""
		error(bin .. " failed (" .. tostring(code) .. "): " .. said)
	end
	return stdout or ""
end

---@param name string
---@param versionArgs string[]
local function findTool(name, versionArgs)
	local override = env.var("LDE_" .. name:upper())
	if override and override ~= "" then return override end
	local code = process.exec(name, versionArgs)
	if code == 0 then return name end
	error("android: cannot find " .. name .. " on PATH")
end

local function highestNdk(sdk)
	local ndkDir = path.join(sdk, "ndk")
	if not fs.isdir(ndkDir) then
		local bundle = path.join(sdk, "ndk-bundle")
		return fs.isdir(bundle) and bundle or nil
	end

	local names = {}
	for entry in fs.readdir(ndkDir) do
		names[#names + 1] = entry.name
	end
	table.sort(names)
	local best = names[#names]
	return best and path.join(ndkDir, best) or nil
end

local function ndkRoot()
	local explicit = env.var("LDE_ANDROID_NDK")
		or env.var("ANDROID_NDK_HOME")
		or env.var("ANDROID_NDK_ROOT")
	if explicit and explicit ~= "" then return explicit end

	local sdk = env.var("ANDROID_HOME") or env.var("ANDROID_SDK_ROOT")
	if sdk and sdk ~= "" then
		local found = highestNdk(sdk)
		if found then return found end
	end

	local home = os.getenv("HOME")
	if home and home ~= "" then
		local mac = path.join(home, "Library", "Android", "sdk")
		local linux = path.join(home, "Android", "Sdk")
		local found = highestNdk(mac) or highestNdk(linux)
		if found then return found end
	end
end

local function hostTag()
	local osName = jit.os == "Windows" and "windows" or jit.os == "OSX" and "darwin" or "linux"
	local arch = jit.arch == "arm64" and "arm64" or "x86_64"
	return osName .. "-" .. arch
end

local function glueDir()
	local explicit = env.var("LDE_ANDROID_GLUE")
	if explicit and explicit ~= "" then return explicit end
	local ndk = ndkRoot()
	if ndk then return path.join(ndk, "sources", "android", "native_app_glue") end
	error("android: set LDE_ANDROID_GLUE or ANDROID_NDK_HOME")
end

local function androidJar()
	local explicit = env.var("LDE_ANDROID_JAR")
	if explicit and explicit ~= "" then return explicit end

	local sdk = env.var("ANDROID_HOME") or env.var("ANDROID_SDK_ROOT") or env.var("LDE_ANDROID_SDK")
	if sdk then
		local platforms = path.join(sdk, "platforms")
		if fs.isdir(platforms) then
			local best, bestLevel
			for entry in fs.readdir(platforms) do
				local level = tonumber(entry.name:match("^android%-(%d+)$"))
				if level and (not bestLevel or level > bestLevel) then
					local jar = path.join(platforms, entry.name, "android.jar")
					if fs.exists(jar) then
						best, bestLevel = jar, level
					end
				end
			end
			if best then return best end
		end
	end

	error("android: set LDE_ANDROID_JAR or ANDROID_HOME")
end

local function sysroot()
	local ndk = ndkRoot()
	if not ndk then return nil end
	local root = path.join(ndk, "toolchains", "llvm", "prebuilt", hostTag(), "sysroot")
	if fs.isdir(root) then return root end
end

--- The NDK's clang wrapper, e.g. aarch64-linux-android24-clang. It already
--- carries the target, sysroot and compiler-rt builtins, so using it avoids
--- asking a host clang to link with a target runtime it does not ship.
---@param target sea.Target
local function ndkCompiler(target)
	local ndk = ndkRoot()
	if not ndk then return nil end

	const bin = path.join(ndk, "toolchains", "llvm", "prebuilt", hostTag(), "bin")
	const wrapper = path.join(bin, target.triple .. "-clang")
	for _, candidate in ipairs({ wrapper, jit.os == "Windows" and (wrapper .. ".cmd") or "" }) do
		if candidate ~= "" and fs.exists(candidate) then
			local code = process.exec(candidate, { "--version" })
			if code == 0 then return candidate end
		end
	end

	-- Some NDK extractions turn the `clang` symlink into a text file. Fall back
	-- to the versioned binary and pass the target/sysroot explicitly.
	local names = {}
	for entry in fs.readdir(bin) do
		if entry.name:match("^clang%-%d+$") or entry.name:match("^clang%-%d+%.exe$") then
			names[#names + 1] = entry.name
		end
	end
	table.sort(names, function(a, b)
		return (tonumber(a:match("%d+")) or 0) < (tonumber(b:match("%d+")) or 0)
	end)
	local best = names[#names]
	return best and path.join(bin, best) or nil
end

---@param compiler string
---@param target sea.Target
local function isNdkWrapper(compiler, target)
	return compiler:find(target.triple .. "-clang", 1, true) ~= nil
end

--- The NDK clang wrapper for a target, or nil when no NDK is installed. A
--- native dependency built for Android must use this rather than a host clang:
--- the wrapper carries the sysroot and target runtime that a bare
--- `clang --target=aarch64-linux-android` does not.
---@param target sea.Target
---@return string?
function android.getNDKCompiler(target)
	return ndkCompiler(target)
end

--- The generated C the static link needs: `luaopen_*` symbols registered in
--- `package.preload`, the FFI libraries' symbol tables registered before the
--- first `lua_State`, and the `ffi.load` remap that sends those libraries to
--- `ffi.C`. Generated by sea.emit so an APK and an executable share one emitter.
---@param staticLink sea.StaticLink?
local function staticShim(staticLink)
	const modules = emit.staticModulePreloads(staticLink?.artifacts or {})
	const syms = emit.staticSymbols(staticLink?.artifacts or {}, true)

	const entries = {}
	for _, alias in ipairs(syms.aliases) do
		entries[#entries + 1] = { alias = alias, static = true }
	end
	const ffiShim = emit.ffiShimSource(entries)

	const lines = {
		syms.includes,
		modules.decls,
		syms.decls,
	}
	lines[#lines + 1] = "/* Fills the symbol registry; called before any lua_State exists. */"
	lines[#lines + 1] = "static void lde_register_all(void) {"
	lines[#lines + 1] = "\t" .. syms.register
	lines[#lines + 1] = "}"
	lines[#lines + 1] = ""
	lines[#lines + 1] = "/* Installs the ffi.load remap and the statically linked C modules in a state. */"
	lines[#lines + 1] = "static int lde_register(lua_State* L) {"
	if ffiShim ~= "" then
		lines[#lines + 1] = string.format(
			'\tif (luaL_loadbuffer(L, %s, %d, "@shim") != LUA_OK || lua_pcall(L, 0, 0, 0) != LUA_OK) return 1;',
			emit.cString(ffiShim), #ffiShim)
	end
	lines[#lines + 1] = '\tlua_getglobal(L, "package");'
	lines[#lines + 1] = '\tlua_getfield(L, -1, "preload");'
	if modules.preloads ~= "" then
		lines[#lines + 1] = modules.preloads
	end
	lines[#lines + 1] = "\tlua_pop(L, 2);"
	lines[#lines + 1] = "\treturn 0;"
	lines[#lines + 1] = "}"
	lines[#lines + 1] = ""
	return table.concat(lines, "\n")
end

---@param target sea.Target
---@param compiler string
---@param stage string
---@param staticLink sea.StaticLink? # objects and libraries linked into libmain.so
local function compileShim(target, compiler, stage, staticLink)
	staticLink = staticLink or {}
	local ljPath = targetModule.getLuajitPath(compiler, target)
	local ldeLib = path.join(ljPath, "lib", "liblde.a")
	if not fs.exists(ldeLib) then
		error("android: LuaJIT dist " .. ljPath .. " has no lib/liblde.a; rebuild it from the fork's lde directory")
	end
	local glue = glueDir()
	local glueC = path.join(glue, "android_native_app_glue.c")
	if not fs.exists(glueC) then
		error("android: missing " .. glueC)
	end

	local cc = env.var("LDE_ANDROID_CC")
	local isWrapper = false
	if not cc then
		cc = ndkCompiler(target)
		if not cc then
			error("android: cannot find an NDK clang under " .. tostring(ndkRoot())
				.. ". Set ANDROID_NDK_HOME or LDE_ANDROID_CC.")
		end
		isWrapper = isNdkWrapper(cc, target)
	end

	local args = {
		"-shared", "-fPIC", "-O2",
		"-I" .. path.join(ljPath, "include"),
		"-I" .. glue,
		"shim.c", glueC, "bundle.S",
	}
	-- Same order as the executable link: the native objects first, then LuaJIT,
	-- then the libraries those objects need.
	for _, object in ipairs(staticLink.objects or {}) do
		args[#args + 1] = object
	end
	args[#args + 1] = ldeLib
	args[#args + 1] = path.join(ljPath, "lib", "libluajit.a")
	for _, lib in ipairs(staticLink.libs or {}) do
		args[#args + 1] = lib
	end
	args[#args + 1] = "-landroid"
	args[#args + 1] = "-llog"
	args[#args + 1] = "-ldl"
	args[#args + 1] = "-lm"
	args[#args + 1] = "-Wl,-z,max-page-size=16384"
	args[#args + 1] = "-Wl,-soname,libmain.so"
	args[#args + 1] = "-o"
	args[#args + 1] = "libmain.so"

	local root = sysroot()
	if root and not isWrapper then
		args[#args + 1] = "--target=" .. target.triple
		args[#args + 1] = "--sysroot=" .. root
	end

	for _, flag in ipairs(split(env.var("LDE_ANDROID_CFLAGS"))) do
		table.insert(args, #args - 1, flag)
	end
	for _, flag in ipairs(split(env.var("LDE_ANDROID_LDFLAGS"))) do
		table.insert(args, #args - 1, flag)
	end

	run(cc, args, { cwd = stage })

	local out = path.join(stage, "libmain.so")
	if not fs.exists(out) then
		error("android: libmain.so was not produced")
	end
	return out
end

local function xmlEscape(value)
	return (tostring(value):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

-- The theme the manifest names. By default the system bars stay visible while the window is
-- laid out under them, which is what an app that pads its own UI by the bar heights expects.
-- Android 15 enforces that layout for apps targeting 35; on older releases the translucent bars
-- make it so, and the material base keeps the action bar and title out of the way. A fullscreen
-- app (a game, a video player) hides the status bar instead and takes its space as well.
--
-- The window may draw into the display cutout from Android 9 on (`cutout`), so the app's own
-- padding is the only thing between its UI and a notch. Before 9 the attribute does not exist.
---@param fullscreen boolean
---@param cutout boolean
local function themeStyle(fullscreen, cutout)
	return string.format([[
<resources>
	<style name="LdeTheme" parent="android:Theme.Material.NoActionBar">
		<item name="android:windowTranslucentStatus">true</item>
		<item name="android:windowTranslucentNavigation">true</item>
		<item name="android:windowActionBar">false</item>
		<item name="android:windowNoTitle">true</item>
		<item name="android:windowFullscreen">%s</item>
%s	</style>
</resources>
]], fullscreen and "true" or "false",
		cutout and '\t\t<item name="android:windowLayoutInDisplayCutoutMode">shortEdges</item>\n' or "")
end

-- The Android version the app says it was made for: what a store asks of a new app. From this one on the
-- system stops sending the back key to an app that has not opted out of its predictive gesture, and a
-- NativeActivity has no other way to hear it, so the manifest opts out (`enableOnBackInvokedCallback`).
const TARGET_SDK = 36

---@param opts table
local function manifest(opts)
	local permissions = {}
	for _, name in ipairs(opts.permissions or {}) do
		permissions[#permissions + 1] = string.format('\t<uses-permission android:name="%s" />\n', xmlEscape(name))
	end
	-- Services the app's own Java code implements. Android starts a service from the APK's
	-- classes.dex and nowhere else, which is why an app with services ships `dex` too.
	local components = {}
	for _, service in ipairs(opts.services or {}) do
		local kind = service.foregroundServiceType
		components[#components + 1] = string.format('\t\t<service android:name="%s" android:exported="false"%s />\n',
			xmlEscape(service.name),
			kind and string.format(' android:foregroundServiceType="%s"', xmlEscape(kind)) or "")
	end
	-- Content providers the same dex implements. An authority belongs to one installed app, so it
	-- starts with this app's id: two editions of an app under different ids can then be installed
	-- side by side.
	for _, provider in ipairs(opts.providers or {}) do
		local actions = {}
		for _, action in ipairs(provider.actions or {}) do
			actions[#actions + 1] = string.format('\t\t\t\t<action android:name="%s" />\n', xmlEscape(action))
		end
		components[#components + 1] = string.format(
			'\t\t<provider android:name="%s" android:authorities="%s.%s" android:exported="%s" android:grantUriPermissions="%s"%s>\n%s\t\t</provider>\n',
			xmlEscape(provider.name), opts.packageName, xmlEscape(provider.authority),
			provider.exported and "true" or "false", provider.grantUriPermissions and "true" or "false",
			provider.permission and string.format(' android:permission="%s"', xmlEscape(provider.permission)) or "",
			#actions > 0 and "\t\t\t<intent-filter>\n" .. table.concat(actions) .. "\t\t\t</intent-filter>\n" or "")
	end
	return string.format([[
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
	package="%s" android:versionCode="%d" android:versionName="%s">
%s	<uses-feature android:name="android.hardware.vulkan.version" android:required="false" />
	<uses-feature android:name="android.hardware.touchscreen" android:required="false" />
	<application android:hasCode="%s" android:extractNativeLibs="true" android:enableOnBackInvokedCallback="false"%s
		android:label="%s" android:theme="@style/LdeTheme">
		<activity android:name="android.app.NativeActivity" android:exported="true"
			android:screenOrientation="fullSensor"
			android:configChanges="orientation|screenSize|keyboardHidden|screenLayout|smallestScreenSize|uiMode">
			<meta-data android:name="android.app.lib_name" android:value="main" />
			<intent-filter>
				<action android:name="android.intent.action.MAIN" />
				<category android:name="android.intent.category.LAUNCHER" />
			</intent-filter>
		</activity>
%s	</application>
</manifest>
]], opts.packageName, opts.versionCode, xmlEscape(opts.versionName), table.concat(permissions),
		opts.hasCode and "true" or "false", opts.icon and ' android:icon="@mipmap/ic_launcher"' or "",
		xmlEscape(opts.label), table.concat(components))
end

--- The key an app is signed with, and where its passwords are. They are named to the signing tools rather
--- than written on their command lines, which every process on the machine can read.
---@class sea.android.Signing
---@field keystore string
---@field alias string
---@field storePassword string # The environment variable it is in, or nothing for the debug key's own
---@field keyPassword string
---@field isDebug boolean

---@return sea.android.Signing
local function signing()
	const keystore = env.var("LDE_ANDROID_KEYSTORE")
	const isDebug = keystore == nil or keystore == ""
	const hasStore = (env.var("LDE_ANDROID_KEYSTORE_PASSWORD") or "") ~= ""
	const hasKey = (env.var("LDE_ANDROID_KEY_PASSWORD") or "") ~= ""
	local alias = env.var("LDE_ANDROID_KEY_ALIAS")
	if alias == nil or alias == "" then alias = "androiddebugkey" end
	return {
		keystore = isDebug and path.join(os.getenv("HOME") or ".", ".android", "debug.keystore") or keystore --[[@as string]],
		alias = alias,
		storePassword = hasStore and "LDE_ANDROID_KEYSTORE_PASSWORD" or "",
		keyPassword = hasKey and "LDE_ANDROID_KEY_PASSWORD" or hasStore and "LDE_ANDROID_KEYSTORE_PASSWORD" or "",
		isDebug = isDebug,
	}
end

---@param keystore string
---@param keytool string
local function ensureKeystore(keystore, keytool)
	if fs.exists(keystore) then return end
	fs.mkdirAll(path.dirname(keystore))
	run(keytool, {
		"-genkeypair", "-v",
		"-keystore", keystore,
		"-storepass", "android",
		"-alias", "androiddebugkey",
		"-keypass", "android",
		"-keyalg", "RSA",
		"-keysize", "2048",
		"-validity", "10000",
		"-dname", "CN=Android Debug,O=Android,C=US",
	})
end

-- e_machine values in the ELF header, for the ABIs the APK targets build.
---@type table<string, number>
local ELF_MACHINE = { ["arm64-v8a"] = 183, ["x86_64"] = 62 }

--- The ELF machine a shared library was built for, or nil when the file is not ELF.
---@param file string
local function elfMachine(file)
	local f = io.open(file, "rb")
	if not f then return nil end
	local header = f:read(20)
	f:close()
	if not header or #header < 20 or header:sub(1, 4) ~= "\127ELF" then return nil end
	local lo, hi = header:byte(19, 20)
	return (lo or 0) + (hi or 0) * 256
end

--- Refuse a library the app names that is built for another machine: it would install and
--- then fail at dlopen on the device, far from its cause.
---@param file string
---@param target sea.Target
local function checkMachine(file, target)
	local want = ELF_MACHINE[target.abi or "arm64-v8a"]
	local machine = elfMachine(file)
	if machine == nil then
		error("android: not an ELF shared library: " .. file)
	end
	if want and machine ~= want then
		error(string.format("android: %s is built for ELF machine %d, not %s. Rebuild it for %s.",
			file, machine, target.abi, target.name))
	end
end

--- The file name a native module ships under in the APK. Android installs only `lib*.so`.
---@param module string # dotted module name, e.g. "image.stb"
local function moduleFileName(module)
	return "libldemod_" .. module:gsub("[^%w]", "_") .. ".so"
end

--- Lua run before the bundle for the artifacts that could not be linked into libmain.so:
--- points `require` and `ffi.load` at the modules shipped in the APK's library directory,
--- under the names `moduleFileName` gave them. Everything else is static and needs no
--- file. Desktop executables do the same by extracting libraries to a temporary directory;
--- an APK can't, since Android does not map code from writable storage.
---@param modules { name: string }[]
local function nativePrologue(modules)
	local entries = {}
	for _, module in ipairs(modules) do
		entries[#entries + 1] = string.format("[%q]=%q", module.name, moduleFileName(module.name))
	end
	return string.format([[
do
	local dir = rawget(_G, "LDE_ANDROID_LIBDIR")
	local files = {%s}
	if dir and next(files) then
		local ffi = require("ffi")
		local map = {}
		for name, file in pairs(files) do
			local full = dir .. "/" .. file
			local leaf = name:match("[^.]+$")
			local bare = leaf:match("^lib(.+)$") or leaf
			local slashed = name:gsub("%%.", "/")
			for _, key in ipairs({ name, leaf, bare, leaf .. ".so", "lib" .. bare .. ".so", slashed .. ".so" }) do
				map[key] = full
			end
			-- A C module answers to require through this; an FFI-only library has no
			-- luaopen_ and is reached through ffi.load below. The bundle runs after this
			-- and overwrites the entry when a Lua module has the same name.
			package.preload[name] = function()
				local open = package.loadlib(full, "luaopen_" .. name:gsub("[.-]", "_"))
				if not open then error("module '" .. name .. "' has no luaopen_ entry", 2) end
				return open(name)
			end
		end
		local load = ffi.load
		ffi.load = function(lib, global)
			local hit = map[lib] or map[lib:match("[^/\\]+$")]
			return load(hit or lib, global)
		end
	end
end
]], table.concat(entries, ", "))
end

--- Lays an app linked as protocol buffers out as the one module of an App Bundle, and builds the bundle:
--- what a store takes, and makes each device's APK from.
---@param stage string
---@param linked string # The directory aapt2 linked the manifest and the resources into
---@param entries string[] # What else the app has, in `stage`: `lib`, and `classes.dex`
---@param zip string
---@param out string
local function buildBundle(stage, linked, entries, zip, out)
	const module = path.join(stage, "base")
	fs.mkdirAll(path.join(module, "manifest"))
	fs.move(path.join(linked, "AndroidManifest.xml"), path.join(module, "manifest", "AndroidManifest.xml"))
	fs.move(path.join(linked, "resources.pb"), path.join(module, "resources.pb"))
	if fs.isdir(path.join(linked, "res")) then fs.move(path.join(linked, "res"), path.join(module, "res")) end
	for _, entry in ipairs(entries) do
		if entry == "classes.dex" then
			fs.mkdirAll(path.join(module, "dex"))
			fs.move(path.join(stage, entry), path.join(module, "dex", entry))
		else
			fs.move(path.join(stage, entry), path.join(module, entry))
		end
	end

	const base = path.join(stage, "base.zip")
	run(zip, { "-q", "-r", base, "." }, { cwd = module })
	-- Libraries are unpacked when the app is installed, as an APK's are here: one that could not be
	-- linked in is opened by its path.
	fs.write(path.join(stage, "BundleConfig.json"),
		'{ "optimizations": { "uncompressNativeLibraries": { "enabled": false } } }')

	const args = {
		"build-bundle",
		"--modules=" .. base,
		"--config=" .. path.join(stage, "BundleConfig.json"),
		"--output=" .. out,
	}
	local bundletool = env.var("LDE_BUNDLETOOL")
	if bundletool == nil or bundletool == "" then
		if process.exec("bundletool", { "version" }) ~= 0 then
			error("android: an App Bundle is built by bundletool: put it on PATH, or set LDE_BUNDLETOOL to the jar from "
				.. "https://github.com/google/bundletool/releases")
		end
		bundletool = "bundletool"
	end
	if bundletool:sub(-4) == ".jar" then
		table.insert(args, 1, "-jar")
		table.insert(args, 2, bundletool)
		bundletool = "java"
	end
	run(bundletool, args, { cwd = stage })
end

--- Signs an App Bundle with the key its store knows the app by. Without one it is left unsigned: the debug
--- key is refused by every store, and one made here would be a key nobody kept.
---@param bundle string
local function signBundle(bundle)
	const key = signing()
	if key.isDebug then
		io.stderr:write("[sea] warning: the App Bundle is unsigned: set LDE_ANDROID_KEYSTORE, LDE_ANDROID_KEYSTORE_PASSWORD "
			.. "and LDE_ANDROID_KEY_ALIAS to sign it for a store\n")
		return
	end
	const args = { "-keystore", key.keystore, "-sigalg", "SHA256withRSA", "-digestalg", "SHA-256" }
	if key.storePassword ~= "" then
		args[#args + 1] = "-storepass:env"
		args[#args + 1] = key.storePassword
		args[#args + 1] = "-keypass:env"
		args[#args + 1] = key.keyPassword
	end
	args[#args + 1] = bundle
	args[#args + 1] = key.alias
	run(findTool("jarsigner", { "-help" }), args)
end

---@param main string
---@param source string # Lua source bundle, without native libraries
---@param compiler string
---@param targetName string
---@param opts? { packageName: string?, label: string?, versionName: string?, versionCode: number?, icon: string?, fullscreen: boolean?, permissions: string[]?, libs: string[]?, dex: string?, services: { name: string, foregroundServiceType: string? }[]?, providers: { name: string, authority: string, exported: boolean?, grantUriPermissions: boolean?, permission: string?, actions: string[]? }[]?, modules: { name: string, path: string }[]?, staticLink: sea.StaticLink? } # icon: a PNG shown in the launcher; fullscreen: hide the status bar; permissions: `uses-permission` names for the manifest; dex: a prebuilt classes.dex with the app's Java code; services: `<service>` entries for classes in that dex; providers: `<provider>` entries for classes in that dex; modules: artifacts with no recoverable objects, still shipped in lib/<abi> and reached through the prologue; staticLink: native code linked into libmain.so
---@return string path # The APK, or the App Bundle for an `aab` target
function android.compileAPK(main, source, compiler, targetName, opts)
	opts = opts or {}
	local target = assert(targetModule.getTarget(targetName))
	const isBundle = target.kind == "aab"
	if target.kind ~= "apk" and not isBundle then
		error("android: " .. targetName .. " is not an APK or App Bundle target")
	end

	-- An app given out in two places needs an id for each: a store signs what it gives out with a key of its
	-- own, and Android neither installs two apps of one id nor updates one with the other's.
	local packageName = env.var("LDE_ANDROID_PACKAGE")
	if packageName == nil or packageName == "" then
		packageName = opts.packageName or ("dev.lde." .. main:gsub("[^%w_]", "_"):lower())
	end
	local label = opts.label or main
	local versionName = opts.versionName or "0.1.0"
	-- A store takes each version code once, so a build server names its own.
	local versionCode = tonumber(env.var("LDE_ANDROID_VERSION_CODE")) or tonumber(opts.versionCode) or 1

	local token = uniqueSuffix()
	local stage = path.join(env.tmpdir(), "lde-apk-" .. token)
	local out = path.join(env.tmpdir(), "lde-apk-" .. token .. (isBundle and ".aab" or ".apk"))
	fs.mkdirAll(stage)

	-- Only artifacts with no recoverable objects still ship as files: static code is
	-- linked into libmain.so. A build cache can hold the same library for several
	-- machines side by side (one per toolchain), so only this ABI's copies ship.
	local abi = target.abi or "arm64-v8a"
	local want = ELF_MACHINE[abi]
	---@type { name: string, path: string }[]
	local modules = {}
	for _, module in ipairs(opts.modules or {}) do
		if elfMachine(module.path) == want then
			modules[#modules + 1] = module
		end
	end

	fs.write(path.join(stage, "shim.c"), SHIM_C_TOP .. staticShim(opts.staticLink) .. SHIM_C_REST)
	fs.write(path.join(stage, "bundle.lua"),
		#modules > 0 and (nativePrologue(modules) .. source) or source)
	fs.write(path.join(stage, "bundle.S"), [[
.globl lde_bundle_start
lde_bundle_start:
.incbin "bundle.lua"
.globl lde_bundle_end
lde_bundle_end:
]])
	fs.write(path.join(stage, "AndroidManifest.xml"), manifest({
		packageName = packageName,
		label = label,
		versionName = versionName,
		versionCode = versionCode,
		permissions = opts.permissions,
		icon = opts.icon ~= nil,
		hasCode = opts.dex ~= nil,
		services = opts.services,
		providers = opts.providers,
	}))

	compileShim(target, compiler, stage, opts.staticLink)

	local aapt2 = findTool("aapt2", { "version" })
	local zip = findTool("zip", { "-h" })
	local jarPath = androidJar()

	-- The app's resources: the theme the manifest names, always, and the launcher icon when one
	-- is given -- the one mipmap the launcher scales down from. Both are compiled into the flat
	-- form aapt2 links, in a single pass over the directory.
	local res = path.join(stage, "res")
	fs.mkdirAll(path.join(res, "values"))
	fs.mkdirAll(path.join(res, "values-v28"))
	local fullscreen = opts.fullscreen == true
	fs.write(path.join(res, "values", "styles.xml"), themeStyle(fullscreen, false))
	fs.write(path.join(res, "values-v28", "styles.xml"), themeStyle(fullscreen, true))
	if opts.icon ~= nil then
		if not fs.exists(opts.icon) then
			error("android: icon not found: " .. tostring(opts.icon))
		end
		local mipmap = path.join(res, "mipmap-xxxhdpi")
		fs.mkdirAll(mipmap)
		fs.copy(opts.icon, path.join(mipmap, "ic_launcher.png"))
	end
	local compiled = path.join(stage, "res.zip")
	run(aapt2, { "compile", "--dir", res, "-o", compiled }, { cwd = stage })
	-- aapt2 links `-R` units with overlay rules, under which a style has to exist already;
	-- this app's are new, so the overlay is allowed to add them.
	local resources = { "--auto-add-overlay", "-R", compiled }

	local unsigned = path.join(stage, "unsigned.apk")
	const linked = path.join(stage, "linked")
	local linkArgs = {
		"link",
		"-o", isBundle and linked or unsigned,
		"-I", jarPath,
		"--manifest", path.join(stage, "AndroidManifest.xml"),
		"--min-sdk-version", tostring(target.apiLevel or 24),
		"--target-sdk-version", tostring(TARGET_SDK),
		"--version-code", tostring(versionCode),
		"--version-name", versionName,
	}
	if isBundle then
		-- What bundletool reads: protocol buffers, in a directory rather than in an APK.
		fs.mkdirAll(linked)
		linkArgs[#linkArgs + 1] = "--proto-format"
		linkArgs[#linkArgs + 1] = "--output-to-dir"
	end
	for _, arg in ipairs(resources) do linkArgs[#linkArgs + 1] = arg end
	run(aapt2, linkArgs, { cwd = stage })

	local libDir = path.join(stage, "lib", abi)
	fs.mkdirAll(libDir)
	fs.copy(path.join(stage, "libmain.so"), path.join(libDir, "libmain.so"))

	-- Extra shared libraries an app brings with it -- a text engine, a codec --
	-- are loaded by the platform's own loader, so they have to be in the APK's
	-- native library directory rather than in the Lua bundle. The app names
	-- them in `android.libs`; each keeps its file name, which is the SONAME
	-- the loader looks for.
	for _, lib in ipairs(opts.libs or {}) do
		if not fs.exists(lib) then
			error("android: extra library not found: " .. tostring(lib))
		end
		checkMachine(lib, target)
		fs.copy(lib, path.join(libDir, path.basename(lib)))
	end

	-- The package manager installs only `lib*.so` files from the APK. A fallback module is
	-- renamed to the `libldemod_<module>.so` the prologue maps it from.
	for _, module in ipairs(modules) do
		fs.copy(module.path, path.join(libDir, moduleFileName(module.name)))
	end
	-- The app's Java code goes in at the root as classes.dex, where the platform's class loader
	-- reads it: services named in the manifest are started from there.
	local entries = { "lib" }
	if opts.dex ~= nil then
		if not fs.exists(opts.dex) then
			error("android: dex not found: " .. tostring(opts.dex))
		end
		fs.copy(opts.dex, path.join(stage, "classes.dex"))
		entries[#entries + 1] = "classes.dex"
	end
	if isBundle then
		buildBundle(stage, linked, entries, zip, out)
		signBundle(out)
		fs.rmdir(stage)
		return out
	end

	local zipArgs = { "-q", "-r", unsigned }
	for _, entry in ipairs(entries) do zipArgs[#zipArgs + 1] = entry end
	run(zip, zipArgs, { cwd = stage })

	local aligned = path.join(stage, "aligned.apk")
	local zipalign = env.var("LDE_ZIPALIGN")
	if zipalign and zipalign ~= "" then
		run(zipalign, { "-f", "4", unsigned, aligned }, { cwd = stage })
	else
		local code = process.exec("zipalign", { "-h" })
		if code == 0 then
			run("zipalign", { "-f", "4", unsigned, aligned }, { cwd = stage })
		else
			fs.copy(unsigned, aligned)
		end
	end

	local apksigner = findTool("apksigner", { "version" })
	const key = signing()
	ensureKeystore(key.keystore, findTool("keytool", { "-help" }))

	run(apksigner, {
		"sign",
		"--ks", key.keystore,
		"--ks-pass", key.storePassword ~= "" and "env:" .. key.storePassword or "pass:android",
		"--key-pass", key.keyPassword ~= "" and "env:" .. key.keyPassword or "pass:android",
		"--ks-key-alias", key.alias,
		"--out", out,
		aligned,
	}, { cwd = stage })
	run(apksigner, { "verify", out })

	fs.rmdir(stage)
	return out
end

return android

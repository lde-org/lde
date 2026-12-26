--- Minimal iOS .app bundle builder: compiles the Objective-C app glue beside
--- the Lua launcher, writes Info.plist from the package's `ios` config and
--- ad-hoc (or identitiy) signs the bundle. The app glue owns UIApplicationMain
--- on the main thread and runs the Lua entry on a secondary thread; see the
--- lifecycle contract in the lde iOS docs.

const uniqueSuffix = require("util.system").uniqueSuffix
const fs = require("fs")
const path = require("path")
const process = require("process")
const env = require("env")
const jit = require("jit")

const targetModule = require("sea.target")
const emit = require("sea.emit")

const ios = {}

-- ── XML property list writer ─────────────────────────────────────────────────

---@param value string
---@return string
local function xmlEscape(value)
	return (value:gsub("[&<>\"']", {
		["&"] = "&amp;",
		["<"] = "&lt;",
		[">"] = "&gt;",
		['"'] = "&quot;",
		["'"] = "&apos;",
	}))
end
ios.xmlEscape = xmlEscape

--- A Lua table is an array when it has at least one element and every key is
--- the sequence 1..n. An empty table encodes as an empty <dict/>: JSON cannot
--- tell an empty array from an empty object, and the one empty container the
--- Info.plist needs (UILaunchScreen) is a dictionary.
---@param value table
---@return boolean
local function isArray(value)
	local count = 0
	for _ in pairs(value) do count = count + 1 end
	if count == 0 then return false end
	local n = #value
	if n ~= count then return false end
	for i = 1, n do
		if value[i] == nil then return false end
	end
	return true
end
ios.isArray = isArray

---@param value any
---@param indent string
---@param out string[]
local function encodeValue(value, indent, out)
	const valueType = type(value)
	if valueType == "boolean" then
		out[#out + 1] = indent .. (value and "<true/>" or "<false/>")
	elseif valueType == "number" then
		if value ~= value or value == math.huge or value == -math.huge then
			error("cannot encode a non-finite number in a property list", 0)
		end
		if value == math.floor(value) then
			out[#out + 1] = indent .. "<integer>" .. string.format("%d", value) .. "</integer>"
		else
			out[#out + 1] = indent .. "<real>" .. string.format("%.17g", value) .. "</real>"
		end
	elseif valueType == "string" then
		out[#out + 1] = indent .. "<string>" .. xmlEscape(value) .. "</string>"
	elseif valueType == "table" then
		if isArray(value) then
			if #value == 0 then
				out[#out + 1] = indent .. "<array/>"
			else
				out[#out + 1] = indent .. "<array>"
				for _, element in ipairs(value) do
					encodeValue(element, indent .. "\t", out)
				end
				out[#out + 1] = indent .. "</array>"
			end
		else
			local keys = {}
			for key in pairs(value) do
				if type(key) ~= "string" then
					error("property list dictionary keys must be strings, got " .. type(key), 0)
				end
				keys[#keys + 1] = key
			end
			if #keys == 0 then
				out[#out + 1] = indent .. "<dict/>"
			else
				table.sort(keys)
				out[#out + 1] = indent .. "<dict>"
				for _, key in ipairs(keys) do
					out[#out + 1] = indent .. "\t<key>" .. xmlEscape(key) .. "</key>"
					encodeValue(value[key], indent .. "\t", out)
				end
				out[#out + 1] = indent .. "</dict>"
			end
		end
	else
		error("cannot encode a " .. valueType .. " in a property list", 0)
	end
end

--- Encode a Lua value as an XML property list document. Dictionaries emit keys
--- in sorted order so the same manifest always produces the same Info.plist.
---@param value table
---@return string
function ios.encodePlist(value)
	if type(value) ~= "table" then
		error("a property list document must be a dictionary", 0)
	end
	const out = {
		'<?xml version="1.0" encoding="UTF-8"?>',
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
		'<plist version="1.0">',
	}
	encodeValue(value, "", out)
	out[#out + 1] = "</plist>"
	return table.concat(out, "\n") .. "\n"
end

--- Deep-merge `extra` over `base`: dictionaries merge recursively, arrays and
--- scalars replace whole. Returns a new table; inputs are not mutated.
---@param base table
---@param extra table
---@return table
function ios.mergePlist(base, extra)
	const result = {}
	for key, value in pairs(base) do result[key] = value end
	for key, value in pairs(extra) do
		const current = result[key]
		if type(value) == "table" and type(current) == "table"
			and not isArray(value) and not isArray(current) then
			result[key] = ios.mergePlist(current, value)
		else
			result[key] = value
		end
	end
	return result
end

--- The generated Info.plist dictionary. `opts.sdk` is "iphoneos" or
--- "iphonesimulator"; `opts.extra` is the manifest's `ios.plist` object, merged
--- last so a package can add keys or override any generated one.
---@param opts { executable: string, bundleId: string, name?: string, displayName?: string, version?: string, build?: string, sdk?: string, hasIcon?: boolean, extra?: table? }
---@return table
function ios.buildInfoPlist(opts)
	const sdk = opts.sdk or "iphoneos"
	const isDevice = sdk == "iphoneos"
	const displayName = opts.displayName or opts.name or opts.executable
	const info = {
		CFBundleDevelopmentRegion = "en",
		CFBundleExecutable = opts.executable,
		CFBundleIdentifier = opts.bundleId,
		CFBundleInfoDictionaryVersion = "6.0",
		CFBundleName = opts.name or displayName,
		CFBundleDisplayName = displayName,
		CFBundlePackageType = "APPL",
		CFBundleShortVersionString = opts.version or "0.1.0",
		CFBundleVersion = opts.build or "1",
		MinimumOSVersion = "15.0",
		CFBundleSupportedPlatforms = { isDevice and "iPhoneOS" or "iPhoneSimulator" },
		UIDeviceFamily = { 1, 2 },
		LSRequiresIPhoneOS = true,
		UILaunchScreen = {},
		UIApplicationSceneManifest = {
			UIApplicationSupportsMultipleScenes = false,
			UISceneConfigurations = {
				UIWindowSceneSessionRoleApplication = {
					{
						UISceneConfigurationName = "Default Configuration",
						UISceneDelegateClassName = "LdeSceneDelegate",
					},
				},
			},
		},
	}
	if isDevice then
		info.UIRequiredDeviceCapabilities = { "arm64" }
	end
	if opts.hasIcon then
		info.CFBundleIconFiles = { "AppIcon" }
		info.CFBundleIcons = {
			CFBundlePrimaryIcon = {
				CFBundleIconFiles = { "AppIcon" },
			},
		}
	end
	return ios.mergePlist(info, opts.extra or {})
end

-- ── Objective-C app glue ─────────────────────────────────────────────────────

-- The glue is compiled with the app executable. It owns main (UIApplicationMain
-- with LdeAppDelegate and LdeSceneDelegate), keeps stdio flowing to the
-- simulator log (os_log, plus the original fd for `simctl launch --console-pty`),
-- starts `lde_ios_run` on a 16 MB-stack thread after launch and exits with its
-- code. Lua reaches it through ffi.C: lde_ios_documents_dir and
-- lde_ios_window_scene are registered in the lde_sym table, and are also plain
-- exported symbols so dlsym(RTLD_DEFAULT, ...) finds them.
local GLUE_M = [==[
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <os/log.h>
#import <dispatch/dispatch.h>
#import <pthread.h>
#import <unistd.h>
#import <fcntl.h>
#import <errno.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <time.h>
#import "lde_sym.h"

/* The Lua launcher generated by sea.emit (lde_ios_run variant). */
extern int lde_ios_run(int argc, char** argv);

static int ldeArgc;
static char** ldeArgv;
static char ldeDocumentsDir[4096];
static os_log_t ldeLog;

static void lde_init_documents_dir(void) {
	if (ldeDocumentsDir[0] != '\0') return;
	@autoreleasepool {
		NSArray<NSString*>* paths = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
		NSString* documents = paths.count > 0 ? paths[0] : nil;
		if (documents != nil) {
			const char* utf8 = documents.UTF8String;
			if (utf8 != NULL) {
				strncpy(ldeDocumentsDir, utf8, sizeof(ldeDocumentsDir) - 1);
				ldeDocumentsDir[sizeof(ldeDocumentsDir) - 1] = '\0';
			}
		}
	}
}

/* Absolute path of the app's Documents directory (UTF-8, static storage). */
const char* lde_ios_documents_dir(void) {
	if (ldeDocumentsDir[0] == '\0') lde_init_documents_dir();
	return ldeDocumentsDir;
}

static UIWindowScene* lde_find_window_scene(void) {
	for (UIScene* scene in UIApplication.sharedApplication.connectedScenes) {
		if ([scene isKindOfClass:[UIWindowScene class]]) {
			return (UIWindowScene*)scene;
		}
	}
	return nil;
}

static void lde_lookup_scene(void* context) {
	UIWindowScene** out = (UIWindowScene**)context;
	*out = lde_find_window_scene();
}

/* The connected UIWindowScene, waiting up to timeoutSeconds for one to attach.
 * UIKit is only touched on the main queue; the Lua thread polls here. */
void* lde_ios_window_scene(double timeoutSeconds) {
	struct timespec start;
	clock_gettime(CLOCK_MONOTONIC, &start);
	double timeout = timeoutSeconds > 0 ? timeoutSeconds : 0;
	for (;;) {
		UIWindowScene* found = nil;
		if (pthread_main_np()) {
			found = lde_find_window_scene();
		} else {
			dispatch_sync_f(dispatch_get_main_queue(), &found, lde_lookup_scene);
		}
		if (found != nil) return (void*)found;
		struct timespec now;
		clock_gettime(CLOCK_MONOTONIC, &now);
		double elapsed = (double)(now.tv_sec - start.tv_sec) + (double)(now.tv_nsec - start.tv_nsec) / 1e9;
		if (elapsed >= timeout) return NULL;
		usleep(20000);
	}
}

/* ── stdio forwarding ─────────────────────────────────────────────────────── */

struct lde_stream {
	int readFd;
	int originalFd;
};

static struct lde_stream ldeOutStream = { -1, -1 };
static struct lde_stream ldeErrStream = { -1, -1 };

static void lde_write_all(int fd, const char* data, ssize_t length) {
	ssize_t offset = 0;
	while (offset < length) {
		ssize_t written = write(fd, data + offset, (size_t)(length - offset));
		if (written <= 0) {
			if (written < 0 && errno == EINTR) continue;
			break;
		}
		offset += written;
	}
}

static void* lde_forward_thread(void* arg) {
	struct lde_stream* stream = (struct lde_stream*)arg;
	char chunk[4096];
	char line[8192];
	size_t lineLength = 0;
	for (;;) {
		ssize_t count = read(stream->readFd, chunk, sizeof(chunk));
		if (count <= 0) {
			if (count < 0 && errno == EINTR) continue;
			break;
		}
		/* Keep the original stream (stdout/stderr) so `simctl launch --console-pty`
		 * still shows the program's output verbatim. */
		lde_write_all(stream->originalFd, chunk, count);
		for (ssize_t i = 0; i < count; i++) {
			char c = chunk[i];
			if (c == '\n') {
				line[lineLength] = '\0';
				os_log_with_type(ldeLog, OS_LOG_TYPE_DEFAULT, "%{public}s", line);
				lineLength = 0;
			} else if (c != '\r') {
				if (lineLength + 1 >= sizeof(line)) {
					line[lineLength] = '\0';
					os_log_with_type(ldeLog, OS_LOG_TYPE_DEFAULT, "%{public}s", line);
					lineLength = 0;
				}
				line[lineLength++] = c;
			}
		}
	}
	if (lineLength > 0) {
		line[lineLength] = '\0';
		os_log_with_type(ldeLog, OS_LOG_TYPE_DEFAULT, "%{public}s", line);
	}
	/* Close the original fd last: the write end of the pipe closes when the
	 * process exits, ending this thread. */
	return NULL;
}

static void lde_start_forwarding(int targetFd, struct lde_stream* stream) {
	fflush(targetFd == STDOUT_FILENO ? stdout : stderr);
	int pipeFds[2];
	if (pipe(pipeFds) != 0) return;
	int original = dup(targetFd);
	if (original < 0) {
		close(pipeFds[0]);
		close(pipeFds[1]);
		return;
	}
	if (dup2(pipeFds[1], targetFd) < 0) {
		close(original);
		close(pipeFds[0]);
		close(pipeFds[1]);
		return;
	}
	close(pipeFds[1]);
	if (targetFd == STDOUT_FILENO) {
		setvbuf(stdout, NULL, _IOLBF, 0);
	} else {
		setvbuf(stderr, NULL, _IONBF, 0);
	}
	stream->readFd = pipeFds[0];
	stream->originalFd = original;
	pthread_t thread;
	pthread_attr_t attr;
	pthread_attr_init(&attr);
	pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
	if (pthread_create(&thread, &attr, lde_forward_thread, stream) != 0) {
		/* Could not start the forwarder: put the original fd back so output is
		 * not lost to a pipe nobody reads. */
		dup2(original, targetFd);
		close(original);
		close(pipeFds[0]);
		stream->readFd = -1;
		stream->originalFd = -1;
	}
	pthread_attr_destroy(&attr);
}

static void lde_install_stdio_forwarding(void) {
	if (ldeLog == NULL) ldeLog = os_log_create("dev.lde", "app");
	lde_start_forwarding(STDOUT_FILENO, &ldeOutStream);
	lde_start_forwarding(STDERR_FILENO, &ldeErrStream);
}

/* ── Lua entry on a big-stack secondary thread ────────────────────────────── */

static void* lde_lua_thread(void* unused) {
	(void)unused;
	int code = lde_ios_run(ldeArgc, ldeArgv);
	fflush(NULL);
	/* The exit code also goes to the unified log: `simctl launch` does not
	 * report the app's exit status, so tests read this line back with `log show`. */
	os_log_with_type(ldeLog, OS_LOG_TYPE_DEFAULT, "lde: exit code %d", code);
	/* The forwarder threads read the pipes and log each line; give them a
	 * moment to drain the last output before the process goes away. */
	usleep(200000);
	_exit(code);
	return NULL;
}

static void lde_start_lua_thread(void) {
	pthread_t thread;
	pthread_attr_t attr;
	pthread_attr_init(&attr);
	/* Lua's parser and programs can recurse deeply; keep well above the 8 MB
	 * iOS main-thread stack. */
	pthread_attr_setstacksize(&attr, 16 * 1024 * 1024);
	int result = pthread_create(&thread, &attr, lde_lua_thread, NULL);
	pthread_attr_destroy(&attr);
	if (result == 0) {
		pthread_detach(thread);
	} else {
		os_log_with_type(ldeLog, OS_LOG_TYPE_ERROR, "lde: failed to start the Lua thread (%d)", result);
	}
}

/* ── Application and scene delegates ──────────────────────────────────────── */

@interface LdeAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation LdeAppDelegate

- (BOOL)application:(UIApplication*)application didFinishLaunchingWithOptions:(NSDictionary*)launchOptions {
	(void)application;
	(void)launchOptions;
	lde_init_documents_dir();
	lde_start_lua_thread();
	return YES;
}

@end

/* The scene delegate creates NO window: winit-ios creates a UIWindow for the
 * scene once the Lua program asks for it. UIKit only needs the class to exist
 * so it is recorded as the scene's delegate. */
@interface LdeSceneDelegate : UIResponder <UISceneDelegate>
@end

@implementation LdeSceneDelegate
@end

/* ── Symbol registration for ffi.C ────────────────────────────────────────── */

static void lde_ios_register_symbols(void) {
	static const lde_sym_entry entries[] = {
		{ "lde_ios_documents_dir", (void*)lde_ios_documents_dir },
		{ "lde_ios_window_scene", (void*)lde_ios_window_scene },
	};
	static lde_sym_table table = { entries, 2, NULL };
	lde_sym_register(&table);
}

int main(int argc, char** argv) {
	ldeArgc = argc;
	ldeArgv = argv;
	lde_ios_register_symbols();
	lde_init_documents_dir();
	lde_install_stdio_forwarding();
	@autoreleasepool {
		return UIApplicationMain(argc, argv, nil, NSStringFromClass([LdeAppDelegate class]));
	}
}
]==]

---@param bin string
---@param args string[]
---@param opts table?
---@return string
local function run(bin, args, opts)
	local code, stdout, stderr = process.exec(bin, args, opts or {})
	if code ~= 0 then
		error(bin .. " failed (" .. tostring(code) .. "): " .. (stderr or stdout or ""), 0)
	end
	return stdout or ""
end

--- Derive a bundle's executable name: the package's leaf name with characters
--- that do not belong in a file name replaced by underscores.
---@param main string
---@return string
local function executableName(main)
	local leaf = main:match("[^/]+$") or main
	local safe = leaf:gsub("[^%w_%-]", "_")
	if safe == "" then safe = "app" end
	return safe
end

---@param staging string
---@param target sea.Target
---@param appDir string
---@param opts { bundleId: string, displayName?: string, version?: string, build?: string, icon?: string, plist?: table?, staticLink?: sea.StaticLink? }
---@param main string
---@param source string|table
---@param compiler string
---@return string appDir
local function buildApp(staging, target, appDir, opts, main, source, compiler)
	if opts.bundleId == nil or opts.bundleId == "" then
		error("iOS apps need a bundle identifier: set \"ios\": { \"bundleId\": \"dev.example.app\", ... } in lde.json", 0)
	end

	const ljPath = targetModule.getLuajitPath(compiler, target)
	const libPath = path.join(ljPath, "lib")
	const ldeLib = path.join(libPath, "liblde.a")
	if not fs.exists(ldeLib) then
		error("iOS: LuaJIT dist " .. ljPath .. " has no lib/liblde.a; rebuild it from the fork's lde directory", 0)
	end

	fs.mkdirAll(appDir)
	const executable = executableName(main)
	const executablePath = path.join(appDir, executable)

	-- The launcher is plain C with the Lua program embedded; the glue is
	-- Objective-C and owns main/UIApplicationMain. Both link with the static
	-- LuaJIT and every statically linked package object the app collected.
	local launcherSource = emit.buildSource(main, source, {}, target.platform, opts.staticLink, { ios = true })
	const launcherPath = path.join(staging, "launcher.c")
	const gluePath = path.join(staging, "glue.m")
	fs.write(launcherPath, launcherSource)
	fs.write(gluePath, GLUE_M)

	-- Signing mode is decided before compiling so a device build without an
	-- identity is still an unsigned .app rather than a failure.
	const sdk = targetModule.getIOSSdk(target)
	const identity = env.var("LDE_IOS_SIGN_IDENTITY")
	const profilePath = env.var("LDE_IOS_PROVISIONING_PROFILE")
	local entitlementsPath
	if sdk == "iphoneos" and identity ~= nil and identity ~= "" and profilePath ~= nil and profilePath ~= "" then
		if not fs.exists(profilePath) then
			error("LDE_IOS_PROVISIONING_PROFILE does not exist: " .. profilePath, 0)
		end
		fs.copy(profilePath, path.join(appDir, "embedded.mobileprovision"))
		const decodedPath = path.join(staging, "profile.plist")
		-- `security cms -D` writes the decoded plist to stdout.
		const decodeCode, decoded, decodeErr = process.exec("security", { "cms", "-D", "-i", profilePath })
		if decodeCode ~= 0 then
			error("Could not decode provisioning profile " .. profilePath .. ": " .. (decodeErr or decoded or ""), 0)
		end
		fs.write(decodedPath, decoded or "")
		entitlementsPath = path.join(staging, "entitlements.plist")
		run("plutil", { "-extract", "Entitlements", "xml1", "-o", entitlementsPath, decodedPath })
	end

	const args = {
		"-target", target.triple,
		"-isysroot", targetModule.getIOSSysroot(target),
		"-O2",
		"-I" .. path.join(ljPath, "include"),
		"-I" .. staging,
		launcherPath,
		gluePath,
	}
	for _, object in ipairs(opts.staticLink?.objects or {}) do
		args[#args + 1] = object
	end
	args[#args + 1] = ldeLib
	args[#args + 1] = path.join(libPath, "libluajit.a")
	for _, lib in ipairs(opts.staticLink?.libs or {}) do
		args[#args + 1] = lib
	end
	-- Export the executable's global symbols (lde_sym, lde_preload and the
	-- lde_ios_* glue functions) so package shims can find them with dlsym.
	args[#args + 1] = "-Wl,-export_dynamic"
	args[#args + 1] = "-framework"
	args[#args + 1] = "Foundation"
	args[#args + 1] = "-framework"
	args[#args + 1] = "UIKit"
	args[#args + 1] = "-lobjc"
	args[#args + 1] = "-o"
	args[#args + 1] = executablePath

	local code, stdout, stderr = process.exec(compiler, args)
	if code ~= 0 then
		const message = (stderr and stderr ~= "" and stderr) or (stdout and stdout ~= "" and stdout) or ""
		error("iOS app compilation failed: " .. message, 0)
	end

	-- Info.plist, the icon and signing.
	if opts.icon ~= nil then
		if not fs.exists(opts.icon) then
			error("ios: icon not found: " .. tostring(opts.icon), 0)
		end
		fs.copy(opts.icon, path.join(appDir, "AppIcon.png"))
	end
	const info = ios.buildInfoPlist({
		executable = executable,
		name = executable,
		bundleId = opts.bundleId,
		displayName = opts.displayName,
		version = opts.version,
		build = opts.build,
		sdk = sdk,
		hasIcon = opts.icon ~= nil,
		extra = opts.plist,
	})
	fs.write(path.join(appDir, "Info.plist"), ios.encodePlist(info))

	if sdk == "iphonesimulator" then
		-- Simulator apps are signed ad-hoc; the simulator only checks that the
		-- signature is present and valid.
		run("codesign", { "--force", "--sign", "-", "--timestamp=none", appDir })
	elseif identity ~= nil and identity ~= "" then
		const signArgs = { "--force", "--sign", identity }
		if entitlementsPath then
			signArgs[#signArgs + 1] = "--entitlements"
			signArgs[#signArgs + 1] = entitlementsPath
		end
		signArgs[#signArgs + 1] = appDir
		run("codesign", signArgs)
	else
		io.stderr:write("[sea] warning: " .. appDir
			.. " is unsigned (set LDE_IOS_SIGN_IDENTITY and LDE_IOS_PROVISIONING_PROFILE to sign for a device)\n")
	end

	return appDir
end

--- Build an iOS .app bundle for an app target (ios-aarch64-app,
--- ios-sim-aarch64-app, ios-sim-x86-64-app).
---@param main string # package name; also the chunk label and default executable name
---@param source string|{ name: string, modules: { name: string, code: string }[] } # bundled Lua/bytecode
---@param compiler string # clang (or lde's xcrun wrapper) for the target
---@param targetName string
---@param opts? { bundleId: string?, displayName?: string?, version?: string?, build?: string?, icon?: string?, plist?: table?, staticLink?: sea.StaticLink? }
---@return string appDir
function ios.compileApp(main, source, compiler, targetName, opts)
	opts = opts or {}
	const target = assert(targetModule.getTarget(targetName))
	if target.kind ~= "app" or not target.ios then
		error("ios: " .. targetName .. " is not an iOS app target", 0)
	end
	if jit.os ~= "OSX" then
		error("iOS builds require macOS with Xcode (xcrun), but the host is " .. jit.os
			.. ". Compile iOS targets on a macOS runner.", 0)
	end

	const token = uniqueSuffix()
	const staging = path.join(env.tmpdir(), "lde-app-" .. token)
	fs.mkdirAll(staging)
	const appDir = path.join(staging, executableName(main) .. ".app")

	const ok, result = pcall(buildApp, staging, target, appDir, opts, main, source, compiler)
	if not ok then
		fs.rmdir(staging)
		error(result, 0)
	end
	return result
end

return ios

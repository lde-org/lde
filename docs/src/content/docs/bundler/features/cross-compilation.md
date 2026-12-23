---
title: Cross Compilation
order: 4
---

You can cross compile your lde package to other platforms by specifying the `--target` flag when running `lde compile`.

This is desirable when you don't care about running the binary and want fast builds for continuous deployment release builds.

> [!WARNING]
> Support for cross compilation is **best effort** and **experimental**.

## Valid Targets

- `linux-x86-64`
- `linux-aarch64`
- `windows-x86-64`
- `windows-aarch64`
- `macos-x86-64`
- `macos-aarch64`
- `freebsd-x86-64`
- `freebsd-aarch64`
- `android-aarch64`
- `android-aarch64-apk`
- `android-x86-64`
- `android-x86-64-apk`
- `android-aarch64-aab`
- `android-x86-64-aab`
- `ios-aarch64`
- `ios-aarch64-app`
- `ios-sim-aarch64`
- `ios-sim-aarch64-app`
- `ios-sim-x86-64`
- `ios-sim-x86-64-app`
- `web`

> [!NOTE]
> You will likely require some additional setup or dependencies on your system such as Windows libraries when targeting that platform.

## Android APK

`android-aarch64-apk` and `android-x86-64-apk` package the program as a
NativeActivity app rather than a standalone binary. The x86-64 APK runs in the
Android emulator:

```sh
lde compile --target android-aarch64-apk --outfile app.apk
```

The build needs the Android SDK (`aapt2`, `apksigner`, `zipalign`), an Android
NDK (`ANDROID_NDK_HOME`), and a JDK's `keytool`/`jar`. It produces a signed,
installable APK; `adb install -r app.apk` runs it.

The manifest carries the application identity and any shared libraries the app
brings itself:

```json
{
  "android": {
    "package": "dev.example.app",
    "label": "Example",
    "versionCode": 1,
    "icon": "assets/icon.png",
    "fullscreen": false,
    "permissions": ["android.permission.READ_MEDIA_AUDIO"],
    "libs": ["libs/libfreetype.so", "libs/libharfbuzz.so"]
  }
}
```

`libs` are copied into the APK's `lib/arm64-v8a` directory, where Android's
loader finds them by `SONAME`, the same way it finds `libvulkan.so`. The app has
no Java code and no console: it runs the bundled Lua program from a
NativeActivity.

`permissions` are written to the manifest as `uses-permission` entries. A
runtime permission is still the user's to grant: the app asks for it, or it is
granted from the system settings (`adb shell pm grant <package> <permission>`).

`icon` is a PNG, relative to the package, shown in the launcher and the recent
apps list. It is packaged as the app's one mipmap, so give it at least 192×192.

The app is laid out edge to edge: it draws under the status bar and the
navigation bar, which stay visible, so it should pad its UI by their heights.
`fullscreen: true` hides the status bar instead, for a game or a video player
that wants the whole screen.

### App Bundles for Google Play

Google Play takes an Android App Bundle rather than an APK. The `-aab` targets
build one from the same configuration:

```sh
export LDE_BUNDLETOOL=bundletool.jar # from github.com/google/bundletool/releases
export LDE_ANDROID_KEYSTORE=upload.keystore LDE_ANDROID_KEY_ALIAS=upload
export LDE_ANDROID_KEYSTORE_PASSWORD=... LDE_ANDROID_VERSION_CODE=42
lde compile --target android-aarch64-aab --outfile app.aab
```

The key is your upload key, which `keytool -genkeypair` makes; `LDE_ANDROID_KEY_PASSWORD`
is needed only when it differs from the keystore's. Without a keystore the bundle is left
unsigned. The same variables sign an APK, which otherwise uses the debug key. Play takes
each version code once, so `LDE_ANDROID_VERSION_CODE` replaces the one in `lde.json`.

Play signs what it gives out with its own key, so an app that is also downloaded from
elsewhere needs another id there: `LDE_ANDROID_PACKAGE` replaces `package`.

An App Bundle also needs a JDK (`jarsigner`), and is not installable itself.

## iOS App

`ios-aarch64-app`, `ios-sim-aarch64-app` and `ios-sim-x86-64-app` package the
program as an iOS `.app` bundle (iOS 15 or later). The plain `ios-aarch64`,
`ios-sim-aarch64` and `ios-sim-x86-64` targets build a static executable
instead. iOS builds run only on macOS with Xcode: lde resolves the compiler and
sysroot with `xcrun --sdk iphoneos|iphonesimulator` and passes
`-target <triple> -isysroot <sdk>` to clang and to package build scripts.

```sh
lde compile --target ios-sim-aarch64-app --outfile app.app
xcrun simctl install booted app.app
xcrun simctl launch --console-pty booted dev.example.app
```

The bundle is ad-hoc signed for the simulator. For a device, set
`LDE_IOS_SIGN_IDENTITY` (and `LDE_IOS_PROVISIONING_PROFILE` to embed the
profile and derive its entitlements); without an identity the device `.app`
is left unsigned and lde prints a warning.

iOS forbids loading code at run time, so every native library is statically
linked into the app executable; a native artifact with no recoverable objects
is a build error. A package build script detects iOS with
`build.target:find("-apple-ios", 1, true)` and the simulator with
`build.target:find("simulator", 1, true)`.

In the built app, `main()` calls `UIApplicationMain` with lde's app and scene
delegates (`LdeAppDelegate`, `LdeSceneDelegate`; the scene delegate creates no
window). The Lua program starts on a 16 MB-stack secondary thread once the app
has finished launching, and the process exits with its exit code when the Lua
entry returns. stdout/stderr are forwarded to the unified log (`os_log`) and to
the original stream, so `xcrun simctl launch --console-pty` shows them.
`ffi.C.lde_ios_window_scene(seconds)` returns the connected `UIWindowScene*`
(or `NULL` after the timeout) and `ffi.C.lde_ios_documents_dir()` returns the
absolute Documents path. Both are registered in lde's symbol table and are
plain exported symbols.

The bundle's `Info.plist` is generated from the `ios` section of `lde.json`;
keys under `plist` are merged last, so any Info.plist key can be added or
overridden (for example `UIFileSharingEnabled` and
`LSSupportsOpeningDocumentsInPlace`):

```json
{
  "ios": {
    "bundleId": "dev.example.app",
    "displayName": "Example",
    "version": "1.0.0",
    "build": "1",
    "icon": "assets/icon.png",
    "plist": {
      "UIFileSharingEnabled": true,
      "LSSupportsOpeningDocumentsInPlace": true
    }
  }
}
```

The `ios` feature flag is on for all iOS targets (device and simulator) and
`macos` stays off there, so dependencies can choose an iOS backend with
`"features": { "ios": ["some-dep"] }`.

## Web

`web` makes a directory of static files, which any web server can serve:

```sh
lde compile --target web --outfile dist
```

LuaJIT does not run in a browser. The app runs on
[lunajit](https://github.com/lunajit/lunajit), an interpreter compiled to WebAssembly
which is compatible with LuaJIT 2.1, including the FFI. It has no JIT compiler,
so Lua code is slower than on a desktop.

Native code of the package and its dependencies is linked into the app. Build
scripts need no changes for this: a shared library made with `build:cc` works
with `ffi.load` and `require` as usual. lde downloads a compiler for
WebAssembly the first time a package has native code. A package without any
needs none. `EM_ASM` and `EM_JS` do not work in native code.

The `web` feature flag is on, and `unix` and `linux` are not. A build script
detects the web with `build.target:find("^wasm32")`, and a module at run time
with `jit.arch == "wasm32"`.

The `web` section of `lde.json` names the page, and the files which the app
opens at run time:

```json
{
  "web": {
    "title": "Example",
    "files": ["assets"]
  }
}
```

Files the app writes to `/data`, which is also its home directory, are kept in
the browser. A browser only allows WebGPU on `https` pages and on `localhost`.

## Using another compiler

If you have an alternate compiler on your system, you can override the default compiler lde uses (clang) with the `SEA_CC` env var.

```sh
SEA_CC=clang lde compile
```

> [!WARNING]
> You should rarely, if ever, need to use this.

This is used by lde to forcibly compile on windows with the llvm-mingw clang in CI, where the toolchain download is not an option.

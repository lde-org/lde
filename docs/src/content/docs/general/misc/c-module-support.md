---
title: Native Modules
order: 11
---

Native modules are supported in lde projects via build scripts. You simply use the `lde-build` api to download any sources you need, and compile the output to the target directory.

## Example

This example builds a module named `socket.core` for a package named `socket`. The library lands at `target/socket/core.so` (or `.dll` on Windows), so `require("socket.core")` finds it.

```lua build.lua
local build = require("lde-build")

-- src/ is copied into the output directory before the script runs, so the
-- source is available at build.outDir .. "/socket.c". build:cc resolves
-- paths from the package directory, so prefix arguments with build.outDir.
local ext = jit.os == "Windows" and "dll" or "so"

build:cc({
	"-shared", "-fPIC",
	"-o", build.outDir .. "/core." .. ext,
	build.outDir .. "/socket.c"
})
```

```lua src/init.lua
local socket = require("socket.core")
print("Here's the output: ", socket)
-- Here's the output: Hello from C!
```

## Libraries for the FFI

A library which you load with `ffi.load` is found in the same way as a C module. Let `build.lua` write it like one, here as `native.so` (`native.dll` on Windows):

```lua build.lua
local build = require("lde-build")
local ext = build:feature("windows") and "dll" or "so"

build:cc({ "-shared", "-fPIC", build.packageDir .. "/native/image.c", "-o", "native." .. ext })
```

In a package called `image`, this loads it:

```lua src/init.lua
local ffi = require("ffi")
local lib = ffi.load(package.searchpath("image.native", package.cpath) or "image.native")
```

`package.searchpath` finds the file with `lde run`, in a bundle, and in every other Lua whose `package.cpath` has your `target/`. A program made with `lde compile` has no such file. There, `ffi.load` knows the library by its name.

> [!TIP]
> The name may have a `lib` in front, like `image.libpng`. It must not be that of a Lua module, or both would be `image.png`.

## Compiled Applications

This also works for packages compiled with `lde compile`.

The object files of your native modules are linked into the executable, so nothing has to be extracted when it starts. This works for what `build:cc` and CMake make, and for rocks.

A library without object files, like one written in Rust or one you downloaded, is saved into the binary as it is, and extracted into a temporary directory at runtime. lde tells you which ones those are.

They do not require lua on the user's system on Windows, macOS, or Linux, as the binary created exports the LuaJIT symbols from lde.

## Distributing as a Library

This all runs at the build time when someone installs your library, so you should make your build script smart enough to build on multiple platforms and ideally depend on as little as possible.

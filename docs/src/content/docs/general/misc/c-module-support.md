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

A library which you load with `ffi.load` is not found by `require`, so your code has to say where it is. In a project it is beside your module. In a compiled program there are no files, and lde puts it on `package.cpath`:

```lua title="src/init.lua"
local ffi = require("ffi")

local name = jit.os == "Windows" and "image.dll" or jit.os == "OSX" and "libimage.dylib" or "libimage.so"
local here = debug.getinfo(1, "S").source:sub(2):match("(.*[/\\])")
local lib = ffi.load(here and here .. name
	or package.searchpath("mypackage/" .. name:match("^[^.]+"), package.cpath)
	or name)
```

Here, `build.lua` of `mypackage` has written `libimage.so` into its output directory.

> [!WARNING]
> `here` is `nil` in a compiled program. Code which only does `here .. name` works with `lde run`, and fails after `lde compile`.

## Compiled Applications

This also works for packages compiled with `lde compile`.

The object files of your native modules are linked into the executable, so nothing has to be extracted when it starts. This works for what `build:cc` and CMake make, and for rocks.

A library without object files, like one written in Rust or one you downloaded, is saved into the binary as it is, and extracted into a temporary directory at runtime. lde tells you which ones those are.

They do not require lua on the user's system on Windows, macOS, or Linux, as the binary created exports the LuaJIT symbols from lde.

## Distributing as a Library

This all runs at the build time when someone installs your library, so you should make your build script smart enough to build on multiple platforms and ideally depend on as little as possible.

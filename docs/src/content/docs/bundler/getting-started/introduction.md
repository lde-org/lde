---
title: Bundler
order: 0
---

You can compile your lua program into single files using lde.

## Lua files

Run this to bundle your project and all of its dependencies into a single .lua file

```sh
lde bundle
```

> [!TIP]
> You can also pass `--bytecode` to compile into a luajit bytecode file (smaller and faster to run). Note you will need to run the file with the same version of LuaJIT lde supports.

All of `src/` and of your dependencies is in it, not only what the program loads, as Lua can `require` a name that it makes up while it runs. Tests are not.

If you use native dependencies, lde bundle will still include them, hence, they are going to be system dependent. Use `--target` to cross compile your program for different platforms.

```sh
lde bundle --target android-aarch64
lde bundle --target windows-x86-64
```

This is only relevant if you use native

## Native executables

Using lde's C compilation support, you can compile your lua program into a native executable.

```sh
lde compile
```

The created executable can run without lua, lde, or any of your dependencies on the user's system. It just _works_.

> [!TIP]
> lde itself is created with `lde compile`!

### How does it work?

This isn't a simple "slaps data in a linker section on an existing binary" like many single executable bundlers do (ie Bun or Deno).

It uses the native C compiler lde incorporates to create a new executable linking luajit with any files in your `/target` folder bundled in as bytecode alongside any native dependencies (.so, .dll).

### Cross Compilation

You can also cross compile your program for different platforms using the `--target` flag.

> [!WARNING]
> Support for cross compilation is best effort and experimental.

```sh
lde compile --target <target>
```

You can read more at [Cross Compilation](/docs/bundler/features/cross-compilation).

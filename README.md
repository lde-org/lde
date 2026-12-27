<div align="center">

<a href="https://lde.sh/">
	<img src="./docs/public/lde-text-nospace.svg" alt="lde logo" width="256" />
</a>

**Everything you need for Lua, in one program.**

[Docs](https://lde.sh/docs/general/getting-started/introduction) · [Packages](https://lde.sh/registry) · [Compare](https://lde.sh/compare) · [Discord](https://lde.sh/discord)

[![Build+Test](https://github.com/lde-org/lde/actions/workflows/nightly.yml/badge.svg)](https://github.com/lde-org/lde/actions/workflows/nightly.yml) [![Latest Release](https://img.shields.io/github/v/release/lde-org/lde?labelColor=2d333b)](https://github.com/lde-org/lde/releases/latest) [![Discord](https://img.shields.io/discord/1473159418257604752?logo=discord&logoColor=white&label=Discord&labelColor=2d333b)](https://lde.sh/discord)

</div>

lde is a runtime, package manager, test runner, profiler and compiler for Lua. It brings its own LuaJIT, installs packages from its registry, LuaRocks and git, and turns your project into a single executable.

```console
$ lde new hello && cd hello
$ lde add json rocks:lpeg
```

```lua
-- src/init.lua
local json = require("json")
local lpeg = require("lpeg")

local word = lpeg.C(lpeg.R("az") ^ 1)
print(json.encode({ hello = word:match("world!") }))
```

```console
$ lde run
{"hello":"world"}
$ lde compile
✓ Compiled hello  1.0 MB
```

`hello` is the whole program: LuaJIT, your code, and both C libraries. It runs on machines without lde or Lua.

## Install

```sh
curl -fsSL https://lde.sh/install | sh     # Linux and macOS
irm https://lde.sh/install.ps1 | iex       # Windows
```

Linux, macOS and Windows on x86-64 and ARM64. There are builds for Android and FreeBSD on the [releases page](https://github.com/lde-org/lde/releases). Update with `lde upgrade`.

## Why lde

**It is fast.** Time to install `busted` with everything it needs, on one machine with Ubuntu 22.04 ([benchmark](./tools/benchmarks)). What has C code is built once for all your projects:

| | First time, empty caches | In another project | Installed already |
| --- | --- | --- | --- |
| **lde** | **2.3 s** | **0.04 s** | **0.007 s** |
| Lux | 3.2 s | 3.0 s | 0.021 s |
| LuaRocks | 13.2 s | 5.3 s | 1.0 s |

**Your rocks work.** C modules, `make`, CMake, patches and all. We install the 500 most popular rocks, without those for Neovim, with lde and with LuaRocks, and [compare every module](./tools/crater). 3 of them work better with LuaRocks, 17 with lde.

**Projects stay apart.** Packages live in the project, and `lde.lock` pins the exact commit of each. Nothing is installed for your whole system unless you ask for it with `lde install`.

**Packages have to ask.** A `build.lua` can only write to its own directory. If it wants to run a compiler or commands, lde asks you first, and those run in a sandbox on Linux, macOS and Windows. (Rocks still build the way LuaRocks does it, without one.)

**Small programs.** Hello world is 640 KB. `lde bloat` shows what takes the space.

## A tour

```sh
lde add gh:owner/repo          # from GitHub; also a path or any git repository
lde test --coverage            # tests, and which lines they ran
lde run --watch                # again after each change, or --hot to keep the state
lde run --profile --memprof    # where time and memory go
lde x rocks:luacheck src       # run a tool without installing it
lde run --target web           # your project in the browser
lde compile --target web       # or android-aarch64-apk, windows-x86-64, …
lde publish                    # share it
```

Compiling for another system needs a compiler for it, like the Android NDK. `lde --help` lists everything else.

A test is a file in `tests/`:

```lua
local test = require("lde-test")

test.it("adds numbers", function()
	test.equal(1 + 1, 2)
end)
```

## Use it with

[Neovim](https://lde.sh/docs/general/guides/using-neovim) · [LÖVE](https://lde.sh/docs/general/guides/using-love2d) · [OpenResty](https://lde.sh/docs/general/guides/using-openresty) · [an existing project](https://lde.sh/docs/general/guides/porting-to-lde)

## Contributing

lde is written in Lua and builds itself. Start with [CONTRIBUTING.md](./CONTRIBUTING.md) and [ARCHITECTURE.md](./ARCHITECTURE.md), or ask on [Discord](https://lde.sh/discord). To report a vulnerability, see [SECURITY.md](./SECURITY.md).

[MIT](./LICENSE)

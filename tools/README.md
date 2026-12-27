# Tools

What is needed to work on lde, and is no part of it. Each directory is a package or a set of files of its own.

| Directory | What it does |
| --- | --- |
| `layers` | Checks the hierarchy in [ARCHITECTURE.md](../ARCHITECTURE.md). Runs for each pull request |
| `crater` | Installs the most popular rocks with lde and with LuaRocks, and compares what works |
| `luarocks-suite` | Runs the tests of LuaRocks against the commands of lde |
| `fuzz` | Runs random commands in random projects, and looks for crashes |
| `benchmarks` | Compares how long lde, LuaRocks and Lux take |
| `harness` | Runs many programs at once, with limits and in a jail. The three above use it |
| `docker` | The images at `ghcr.io/lde-org/lde` |
| `luarocks` | The rockspec with which `luarocks install lde` works |

`crater` and `fuzz` run code of strangers and random commands, so they need Linux with
[bubblewrap](https://github.com/containers/bubblewrap). Nothing outside of their directory can be written to, and your home
is empty in there.

## crater

```sh
cd tools/crater
lde run                                               # the 500 most popular ones, with the lde that you have
lde run -- --count 50 --lde ../../packages/lde/lde    # fewer, with another lde
lde run -- luaposix lgi                               # only these
```

Several are tried out at the same time, in a directory below `/tmp`. Each one is shown as soon as it is done, and at the
bottom you see how far it is.

For each rock, every module is loaded in both installations, and its fields are compared:

- `same`, `better`: it works with lde.
- `broken`: it works in neither way. Most of these need OpenResty, Neovim or a C library which is not installed.
- `worse`: a mistake of lde. What was installed stays in `/tmp/lde-crater/rocks/<name>`, and all details are
  in `/tmp/lde-crater/reports.json`.

It needs `luarocks` and `luajit` in `/usr/bin`. Rocks which use a C library need its headers. If you do not want to install
those, `--sysroot <dir>` names a directory with a `usr/include`.

`rocks.txt` has the names in the order of their downloads. `--update 1000` reads them from luarocks.org again.

## luarocks-suite

```sh
cd tools/luarocks-suite
lde run                    # build, install, make, deps, remove, test, external, loader and quick
lde run -- build --verbose
```

The tests of LuaRocks start `luarocks`. Here they start a program which does the same with `lde add`, `lde install`,
`lde remove` and `lde test`, and shows what came out as a tree of LuaRocks. What lde has no counterpart for, like `--keep`,
is counted on its own, with the reason. A test which fails is a mistake of lde, or a difference which is not in the list in
`src/runner.lua` yet.

It needs `git`, a C compiler and `unzip`, and downloads a few rocks.

## fuzz

```sh
cd tools/fuzz
lde run -- --count 1000 --lde ../../packages/lde/lde
lde run -- --seed 226 --count 1                       # the same project and commands again
```

A finding is a crash, a trace of the stack, or a command without an end. Its project stays in `.fuzz/<seed>`.

# Architecture

The code is a hierarchy. Every folder is a layer, which may use itself and the layers below it, never one above. Files
do not use each other in circles, and none is longer than 300 lines. `lde -C tools/layers run` checks all of this, and runs
for each pull request together with `lye check packages tools`.

## Packages

| Package | What it is |
| --- | --- |
| `lde` | The program: commands, their output, GitHub, the server for web apps |
| `lde-core` | What the commands are made of: packages, installs, builds, tests, programs |
| `lde-registry` | The list of packages at [lde-org/registry](https://github.com/lde-org/registry) |
| `lde-build` | `require("lde-build")` in a `build.lua` |
| `lde-test` | `require("lde-test")` in a test, and what runs tests inside of their Lua state |
| `util` | Hashes |

## Layers of `lde-core`

From the lowest to the highest:

| Folder | What it does |
| --- | --- |
| `base` | Output, errors, JSON, timings, versions, targets |
| `home` | The directory of lde, `~/.lde`, and its settings |
| `sandbox` | Locks a process in, with what the system has for that |
| `fetch` | Downloads into `~/.lde`: git, archives, rocks, the registry |
| `package` | What a package says about itself: `lde.json`, `lde.lock`, rockspecs, features |
| `native` | C compilers, toolchains, static libraries |
| `language` | Teal |
| `run` | Lua states, programs, profiles |
| `build` | `build.lua` and rockspecs, rebuilt only if something changed |
| `install` | The graph of dependencies, and the builds of it at the same time |
| `bundle` | All modules in one Lua file |
| `compile` | Programs, shared libraries and apps, with [sea](https://github.com/codebycruz/sea) |
| `testing` | Test files, each in a process or thread of its own, and coverage |
| `watch` | `--watch` and `--hot` |
| `scaffold` | New projects |

A package is only data. What is done with it is a function of a higher layer:

```lua
local package = packages.open(dir)
install.dependencies(package)
build.run(package)
runPackage.file(package)
```

## Layers of `lde`

`util`, `github`, `testing` (what `lde test` prints), `web`, `cli` (options, help, completions), `commands`, `init`.

Each file in `commands` describes itself: its options, its help, and what it runs. A new command is a new file there and
its name in `cli/list.lua`.

## Build scripts

Code of strangers, so there are three walls, each for what gets through the one before:

1. `lde-build/guest.lua`: a Lua state without `os`, `io`, `ffi` and `load`. `places.lua` checks where each path really leads.
2. `build/permission.lua`: the process that installs asks the user before `:cc`, `:sh` and a variable that may be a secret. What an answer is for comes from `build/origin.lua`, never from the package. The script is not read for that: the worker asks through `build/channel.lua` at the moment it needs something, and is halted until `build/broker.lua` has the answer.
3. `sandbox`: the worker locks itself in, and starts each tool as `lde __sandbox`, which has no network and a clean environment. `build/confinement.lua` says what they may use.

## Code of others

`build/rock/launcher.lua` starts everything that a rock wants to run, and `build/broker.lua` answers a build.lua. Both ask
`build/permission.lua` first, and `sandbox/` locks in what is started. A build backend of LuaRocks is Lua, and runs in
`lde __rock-backend`, never in lde itself. What a rockspec names is checked by `build/rock/bounds.lua`, as lde copies that
without a sandbox.

## When something is built again

`build/inputs.lua` compares what a package consists of, and `build/record.lua` what its build used besides that, and what
it made. The worker notes that in `lde-build/usage.lua`: each function of `build` which gets at something says so there.
`install/target.lua` asks both at every `lde run`, for all packages with a `path`, so that has to stay fast: sizes and
times first, and contents only if these are different.

`install/owners.lua` says which package a file in `target/` is of. A bundle has only what the program needs, though
`lde test` has installed more there.

## Things with kinds

What exists in several kinds has one interface, and a table with one file for each kind. To add a kind, add a file:

| Interface | Kinds |
| --- | --- |
| `lde.install.Source` | `install/source/`: a directory, git, an archive, a rock, the registry |
| `lde.compile.Kind` | `compile/kinds/`: executable, shared library, Android, iOS, web |
| `lde.sandbox.Backend` | `sandbox/`: Linux, macOS, Windows |
| Build types of rocks | `build/rock/backend/` |
| Test runners | `testing/external/` |

## Output and errors

Only `base/console.lua` and `base/progress.lua` print. Results go to stdout, everything else to stderr. What cannot go
on calls `errors.raise(message, { hint = ... })`; what a caller may handle returns `nil, message`.

## Libraries in other repositories

They know nothing about lde: they print nothing, read none of its files, and return `nil, message` on failure.

| Library | What it does |
| --- | --- |
| `sea` | Makes executables, shared libraries, Android, iOS and web apps |
| `prof` | CPU, memory and JIT profiles |
| `tui`, `ansi` | Keys, prompts, lists, progress and colors in a terminal |
| `fetch` | HTTP. `lde-core.fetch.http` has the one pool of connections |
| `rocked` | Rockspecs, and the list of rocks on luarocks.org |
| `semver` | Versions |

## Tests

`lde test` in a package. Tests use the public functions, one test for each behavior, without the internet: the servers
and repositories they need are in `tests/lib`. Each file has a temporary directory of its own, so all files can run at
the same time.

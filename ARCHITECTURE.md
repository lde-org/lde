# Architecture map

This is a guide to the repository as it exists today. The package boundaries
are not clean layers: `lde-core` coordinates most of the product, and several
packages depend on details owned by other packages. Use this map to find the
current implementation before deciding where a change belongs.

## Packages

| Package | Current responsibility | Start here |
| --- | --- | --- |
| `lde` | CLI entry point, command implementations, GitHub publishing/auth, and user prompts | `packages/lde/src/init.lua`, `packages/lde/src/commands/` |
| `lde-core` | Package model, dependency resolution and installation, builds, runtime, global state, compilation and bundling | `packages/lde-core/src/init.lua`, `packages/lde-core/src/package/` |
| `lde-build` | API exposed to package `build.lua` scripts (`require("lde-build")`) | `packages/lde-build/src/build.lua` |
| `lde-registry` | Client and data model for lde's git-backed package registry | `packages/lde-registry/src/` |
| `lde-test` | The API of tests (`require("lde-test")`) and what runs them in their Lua state | `packages/lde-test/src/` |
| `util` | Shared small helpers, including hashing and lazy loading | `packages/util/src/` |

### Libraries beside this repository

These know nothing about lde: they print nothing, read no settings and no files of lde, and return
`nil, message` when something fails. They live in repositories of their own.

| Library | What it does | What connects it to lde |
| --- | --- | --- |
| `sea` | Turns Lua code into executables, shared libraries, Android, iOS and web apps | `lde-core/src/builder.lua`: settings, warnings, downloads |
| `luaprof` | CPU, memory and JIT profiles of a Lua state | `lde-core/src/profiling.lua` |
| `tui` | Keys, prompts, lists and progress in a terminal | `lde-core/src/progress.lua`, `lde/src/util/prompt.lua` |
| `ansi` | Colors, and the width of text with colors | `lde-core/src/console.lua` |
| `rocked` | Rockspecs: reading and building them | `lde-core/src/package/rockspec/` |
| `luarocks` | The list of rocks, and where they are | `lde-core/src/rocks/` |
| `semver` | Versions and ranges | |
| `dirlock` | Locks between processes, for a directory | |

### What lde prints

Everything goes through `packages/lde-core/src/console.lua`: `success`, `added`, `removed`, `changed` and `info`
for results on stdout, `status`, `warning`, `error` and `hint` for stderr, `table` for columns. What takes long is
shown by `packages/lde-core/src/progress.lua`. A command that fails calls `errors.raise(message, { hint = ... })`.

`packages/*/lde.json` is the source of dependency declarations. The table
describes intended responsibilities; the dependency manifests and imports are
the more reliable record of actual coupling.

## Main paths through the code

### CLI startup

`packages/lde/src/init.lua` parses global options and dispatches to a module in
`packages/lde/src/commands/`. Commands usually open a `lde-core` package and
call its methods. Shared command descriptions and option help live in
`packages/lde/src/commands/usage.lua`.

### Install and build

For `lde sync`, the path is:

1. `packages/lde/src/commands/sync.lua` opens the root package.
2. `packages/lde-core/src/package/install/init.lua` coordinates runtime and
   development dependency installs.
3. `package/install/resolve.lua` resolves dependency declarations into nodes;
   `package/install/scheduler.lua` starts builds when their required
   dependencies are ready.
4. `packages/lde-core/src/package/build.lua` checks build inputs and runs a
   build. It may start lde's hidden `__build-pkg` worker through
   `packages/lde/src/init.lua`; otherwise the build runs in process.
5. The root package is built by `pkg:build()` in the command after dependency
   installation.

`lde run` follows the same install/build path before running the entry point.
`lde compile` and `lde test` also use package and install behavior from
`lde-core`, so a change to those shared paths can affect several commands.

### A package `build.lua`

The runner and environment setup are in `packages/lde-core/src/package/init.lua`
(`defaultBuildFn` and `Package:runBuildScript`). The script receives the
`lde-build` API from `packages/lde-build/src/build.lua`. During an install,
`package/build.lua` can delegate execution to the hidden worker so independent
builds can overlap. A policy that must apply to dependency scripts belongs in
the parent build path, before that worker is started.

## Finding the right place for a change

- CLI syntax, option parsing, and command output: `packages/lde/src/commands/`
  and `packages/lde/src/commands/usage.lua`.
- Package metadata and public package methods: `packages/lde-core/src/package/`
  and `packages/lde-core/src/package/init.lua`.
- Dependency graph resolution: `packages/lde-core/src/package/install/resolve.lua`.
- Install scheduling and build ordering: `packages/lde-core/src/package/install/scheduler.lua`.
- Build stamps and build execution: `packages/lde-core/src/package/build.lua`.
- Runtime execution and Lua states: `packages/lde-core/src/runtime.lua` and
  `packages/lde-core/src/package/run.lua`.
- `lde test`: `packages/lde-core/src/package/test/` runs the tests of one package, `packages/lde/src/testing/` shows
  the results and tests several packages.
- Tests: the matching `packages/<package>/tests/` directory. CLI behavior is
  generally tested in `packages/lde/tests/`; package/install/build behavior is
  generally tested in `packages/lde-core/tests/`.

## Coupling to keep in mind

- `lde-core` is a broad coordination package, not a small domain library. It
  integrates registry, LuaRocks, native toolchain, build, runtime, and package
  behavior.
- Build and install code are coupled: `package/build.lua` reads the install
  scheduler's destination helper, while the scheduler invokes package builds.
- Some execution paths cross the CLI/core boundary: the core launches a hidden
  CLI worker for builds, and that worker calls back into core.

When changing one of these areas, trace both the direct call and the command
that reaches it. A change that looks local may also affect dependency builds,
worker execution, or another CLI command.

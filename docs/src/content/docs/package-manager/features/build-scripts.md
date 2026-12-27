---
title: Build Scripts
order: 0
---

To support native dependencies, lde supports build scripts. These are stored at the root of your package, named `build.lua`.

If one is present, instead of symlinking your src directory to your target directory, lde will copy your source folder into target, and then run the build script to populate the newly created dir.

This allows you to do things like preprocess your files, pull in and compile a C module for use in lua, etc. This is all accomplished using the [lde-build](/docs/package-manager/api/build) API.

## What a build script can do

A build script is code of somebody else that runs on your machine, so lde locks it in. It has the `lde-build` API and the plain functions of Lua (`string`, `table`, `math`, `bit`, `require` for modules of the package and its dependencies). `os.getenv` is there as well. There is no other `os`, and no `io`, `ffi`, `debug` or `load`.

- It can write to its output directory and `build.cacheDir`, and read its package and its dependencies. Nothing else, also not through links.
- It downloads with `build:fetch`, over HTTPS.
- It has 60 seconds of processor time and 512 MB of memory. The system enforces that, so it also ends a search with a bad pattern.

`build:cc`, `build:sh`, `build:make` and `build:lua` start programs, which could do anything. So a downloaded package needs your permission for them. One permission is for all programs, as a compiler can start others as well. The script is halted at the call until you have answered, and goes on from there. The same is true for a variable of the environment that is set and could be a secret:

```
? Allow native to run the C compiler? ❯ yes   always   no
```

Choose with the arrows and enter, or press the first letter. "Yes" holds until lde ends. A line above says so if the package is neither from the registry nor from luarocks.org, or if your system has no sandbox.

What they start is locked in by the system, too: on Linux with Landlock and seccomp, on macOS with its sandbox, and on Windows with a restricted token. They can use the internet, but on Linux and macOS no local sockets, as services like D-Bus would start programs outside of the sandbox for them. On Windows, HTTPS fails for tools that use the TLS of Windows itself, like `curl.exe` and `cargo`, as it refuses programs with such a token. `build:fetch` works everywhere. They can only write to their own build directory, cannot read your files, and see a small set of environment variables, and a home directory of their own.

"Always" holds for a package in the registry, and only for the versions which the registry has. For a dependency with a `git` or `archive` of its own, it holds for that exact commit or archive. The answers are in `~/.lde/approvals.json`.

Your own package and dependencies with a `path` are never asked for, but locked in all the same.

### Packages of LuaRocks

A rock is treated in the same way. lde asks before it compiles C code of a rock, and before it runs `make`, `cmake`, a command of the rockspec or a build backend, and locks them in. A rock with nothing but Lua is only copied.

"Always" holds for a rock of luarocks.org by its name, and only for the source which its rockspec there names. In `trusted`, it is `rocks:` and the name: `"trusted": ["rocks:lpeg"]`.

### Without anybody to ask

In CI nobody can answer. If the variable `CI` is set, as it is on GitHub and GitLab, compilers and commands are allowed without a question, as long as the system can lock them in. FreeBSD cannot, so lde warns there and goes on. In a container, pass the variable on: `docker run -e CI`. Downloads never need permission. Reading a variable that is set does, as it could be a secret.

Where nobody can answer and this does not apply, the install fails. Say in your `lde.json` which dependencies you trust, by their name in the registry:

```json lde.json
{
	"trusted": ["json", "curl-sys"]
}
```

The `trusted` of a dependency means nothing. To allow everything, use `lde --trust` or set `LDE_TRUST=1`.

### Scripts for an older lde

| Before | Now |
| --- | --- |
| `os.getenv("NAME")` | `build:env("NAME")` |
| `os.getenv("LDE_OUTPUT_DIR")` | `build.outDir` |
| `io.open(file)` | `build:read(file)`, `build:write(file, text)`, `build:exists(file)` |
| `os.execute(command)`, `io.popen(command)` | `build:sh(command)`, which returns the output |
| `package.config` | `"/"` works everywhere |
| `git rev-parse HEAD` | `build:commit()` |
| Anything with `ffi` | `build:lua("generate.lua")` |

## Caching

A build script runs again when something changes that it depends on. You do not have to say what that is, as lde notes it while the script runs:

- `src/`, `build.lua`, and the fields of `lde.json` which a build can see
- files it reads, copies or looks for, also in other places than `src/`, and which files are in a directory it scans
- modules it requires from its dependencies
- the headers of C code it compiles with `build:cc`, and the compiler
- variables it reads, and the commit if it asks for that
- its results: if one is deleted or changed, it is made again

Nobody knows what a command of `build:sh` or a program of `build:lua` reads. So with one of these, every file of the package counts, and of its dependencies with a `path`, but for `target/`, `node_modules/` and what starts with a dot.

lde does not see a new version of a tool like CMake, nor another answer of a server to `build:fetch`. Delete `target/` after such a change.

## Examples

### Native module

This example downloads a C source file, compiles it, and places the resulting `.so` next to the package entry point:

```lua build.lua
local build = require("lde-build")

local source = build:fetch("https://example.com/foo.c")
build:write("foo.c", source)
build:cc({ "-c", build.outDir .. "/foo.c", "-o", build.outDir .. "/foo.o" })
build:cc({ build.outDir .. "/foo.o", "-o", build.outDir .. "/foo.so" })
```

### Preprocessing

This example is used in the [hood](https://github.com/bycruz/hood) graphics library to include C header files into `ffi.cdefs`:

```lua build.lua
local build = require("lde-build")

local init = build:read("init.lua")

local escapes = {
	["\\"] = "\\\\",
	["\""] = "\\\"",
	["\n"] = "\\n",
	["\r"] = "\\r",
	["\t"] = "\\t"
}

local preprocessed = string.gsub(init, "%[%[#embed \"([^\"]+)\"%]%]", function(filename)
	local content = build:read(filename)
	return '"' .. (content:gsub("[\\\"\n\r\t]", escapes)) .. '"'
end)

build:write("init.lua", preprocessed)
```

## When a package is built

Your own package, and dependencies with a `path`, are built in your project whenever their files change.

A dependency that was downloaded is only built once. All your projects share the result, which is in `~/.lde/cache/builds`. It is built again if something else would come out: with another version, other features, another target or compiler, or if a variable has changed that the script has asked for.


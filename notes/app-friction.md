# What gets in the way when somebody builds an app with lde

On 2026-12-27, eight agents (DeepSeek v4.1 flash) each built an app with lde 0.12.0-dev on Linux x86-64. They had never seen lde. They had the binary, an empty lde home and a copy of the docs, and were told not to read the source of lde.

| App | Result |
| --- | --- |
| JSON API with SQLite | Works, also as one executable, after two workarounds for `superfast` |
| Static site generator | Works, also as a Windows program after renaming files by hand |
| Snake in the browser, with `lpeg` | Works, tested in Node with a stand-in for the page |
| C image library and a chart tool, as a monorepo | Works |
| Link checker with parallel requests | Works, after a workaround for `HEAD` |
| `lua_cliargs` and `penlight` moved to lde | All their tests pass, but not with `lde test` |
| Shared library for C and Python | Works |
| Kanban board for the terminal, in Teal | Works |

**How to read this.** "Checked" means that it was repeated afterwards with a minimal example, or read in the code. "Reported" means that only an agent saw it. The number says how many of the eight ran into it.

The chains of thought of the agents could not be read. What follows is from the commands they ran, what they got, their reports, and journals in which they wrote down what they believed at each point where they hesitated. Six of them began the journal in the middle of their work, and two after it, so some of it is from memory.

## Bugs in lde

### 1. After `lde update`, the lockfile has no entry for what was updated (checked, 1)

```sh
lde sync              # path 0.1.0
lde update path       # "~ path  0.1.0 → 0.1.1", "✓ Updated 1 package"
lde sync --locked     # error: Lockfile is out of date: 'path' is not pinned
```

`lde.json` has the new version, `lde.lock` has nothing for `path`, and `target/path` is still the old one until something installs. Whoever commits after `lde update` breaks a CI which uses `--locked`. This was with an exact version (`"0.1.0"`). With `^0.1.0` there was nothing to update, so that case is not known.

### 2. Rocks with C code are missing in Windows programs that were made on Linux (reported, 1; the cause is in the code)

`lde compile --target windows-x86-64` succeeds, and the program says `module 'lfs' not found`. `build/rock/native.lua` picks `.dll` or `.so` by the system it runs on (`jit.os`), and what embeds the libraries looks for `.dll` by the target (`native/extensions.lua`). Copying `target/lfs.so` to `target/lfs.dll` made the program work in Wine.

### 3. No profile if the program calls `os.exit` (checked, 1)

`lde run --profile` prints nothing at all then, without a word about it. Every command line tool with an exit code ends like that.

### 4. `lde test` does not run busted if there is an `lde.json` (checked, 1)

The docs say it runs busted "if there is a `.busted` or a `spec/`". It only does in a package which has a rockspec and no `lde.json`. Others get `No tests directory found in package: …/tests`. So exactly those who follow the guide for porting lose `lde test`. `lde x rocks:busted` works.

### 5. Rocks which use `luaL_getn` do not compile (checked, 2)

`yaml` fails, and with it all which need it, like `lua-markdown-extra`. Lua 5.1 has it as a macro for `lua_objlen`, and LuaJIT does not. lde already helps with `luaL_reg` in the same way.

### 6. After a failed install, `target/` keeps what is not in `lde.json` any more (reported, 1)

`yaml` failed, was removed from `lde.json`, and `lde sync` left `target/yaml` and `target/lub`. A second try with nothing else in the project cleaned up, so it depends on something that is not known yet.

## Bugs in our packages

### 7. `superfast` never answers a request that is larger than its buffer (checked, 1)

5 000 bytes: 200. 20 000 bytes: no answer. The agent found that `conn.st.inflight` stays at "receiving" when a part has arrived, so it never asks for the rest. Resetting it in `onRecv` fixed it.

### 8. A compiled program with `superfast` ends at once (checked, 1)

`[string "superfast.io_uring"]:220: attempt to concatenate a nil value`. It looks for `liburing.so` beside its own file with `debug.getinfo`, and in a program there is no file. The same will happen to every package which does that. See 13 for the docs.

### 9. `HEAD` requests hang in `fetch` (checked, 1)

`fetch("https://example.com/", { method = "HEAD" })` waits until the timeout, and without one for ever. `curl-sys` sets the name of the method, but not `CURLOPT_NOBODY`, so curl waits for a body that never comes. It cost the agent five minutes.

## What they expected to be different

### 10. The name of the package in `require` (checked, 3)

Two made `src/<package>/server.lua` for `require("<package>.server")`, and one of them then tried a plain `require("server")`. The third had to rename each module of two projects. It is in the docs, in `general/getting-started/introduction.md`, but not where they looked: in the pages about running, tests and the manifest. One had read the sentence and did it wrong all the same. The error of `lde run` has a hint which names the right module, and that was praised. The same mistake in `lde test` only shows the list of files.

- Say it with a tree of files, not with one sentence, and in the text about `lde new` too.
- Give the same hint in `lde test`.

### 11. `lde add` does not install (checked, 3)

They expected it from npm, cargo and others. The help says "so the lockfile stays in sync", but there is no lockfile after it, and `lde tree` says "it was not installed yet". `lde remove` does write the lockfile, but leaves `target/`. So `add`, `remove` and `update` each leave another state.

- Best: all three install at the end, which also fixes 1.
- At least: print ``run `lde sync` to install``, and correct the help.

### 12. `lde new` makes files nobody explains (checked, 5)

`lye.json` and `AGENTS.md` were taken for leftovers of another tool, "looks like a rebrand leftover". Five of eight wrote that down. One line in the docs, or in the output of `lde new`, would do.

### 13. Smaller ones

- `lde new .` fails with "Directory . already exists". It could point to `lde init`. (checked, 1)
- `lde run` in a subdirectory does not find the package above it. Others do. (checked, 1)
- `lde build` does not exist. A hint could say that `lde run`, `lde test` and `lde compile` build. (checked, 1)
- The scaffold for Teal has `ldx` in its `check` script. That only exists after `--setup`, so not in the Docker images, and not with a binary that was only downloaded. `lde x` always works. (checked in the code, 1)
- `lde run scratch.tl` compiles all of `src/` first, and fails if there is an error in it. (checked, 1)
- The profiler shows `src/init.lua:643` without the package. Most packages have an `src/init.lua`. (reported, 1)
- `lde add` cannot add an optional dependency or a feature, and its help says never to edit `lde.json` by hand. (reported, 1)
- `lde sync` counts an optional dependency which is off. (reported, 1)
- `lde --ensure-mingw` does nothing on Linux, and does not say so. (reported, 1)
- `json.encode({})` is `[]`. (checked, 1)

## Missing in the docs

| What | Where they looked | Who |
| --- | --- | --- |
| How a package with FFI finds its own library, in a project and in a program. Code with `debug.getinfo` breaks in programs | C modules, build scripts, bundler | 2 |
| Compiling for Windows from Linux: which packages of the system, `CC_windows_x86_64`, that `mingw` of Fedora needs `libgcc` | Cross compilation, Windows toolchain | 2 |
| `NULL` for a `ptr` in a shared library is not `nil`, but for a `string` it is. That was a crash: `ffi.cast` first, then compare (checked) | Shared libraries | 1 |
| Keys in `web.events()`: only `pointerdown` is shown | Web apps | 1 |
| The page already has a `<canvas id="canvas">` | Web apps | 1 |
| How to test an app for the web | Test runner, web apps | 1 |
| The name of the file: `<name>.so`, `<name>-web/` | Shared libraries, web apps | 2 |
| `lde bundle` takes all files of `src/`, not only those which are needed | Bundler | 1 |
| Types in Teal: `.d.tl` for packages, no `string?`, `is` to narrow, and that `tl` reads the copies in `target/` | Teal | 1 |
| Porting: names in `package.loaded`, `lpath` in `.busted`, `luacheck .` also reads `target/` | Porting guide | 1 |
| `package.path` has only `target/`, not `./?.lua` | Runtime | 1 |
| That installed tools are in `~/.lde/tools`, which has to be in `PATH` | Executing packages | 1 |
| The options of `lde new` without questions | Introduction | 2 |
| Whether `lde publish --dry-run` needs a login or a commit | Publishing | 1 |
| What a package of the registry can do, without installing it and reading its source | `lde search`, registry | 1 |

`build:cc` is shown with and without `"cc"` as the first argument in `api/build.md`. Both may be right, but nothing says so.

## What they liked

- `lde test`: fast, and errors with the values and the line. Most who wrote tests said that.
- `lde compile`: one command, one file. The chart tool was moved away, its project hidden, and it still worked. So did the API, after the workaround for 8.
- C code without setup: `lpeg` in the browser, SQLite, `json`, and an own `build.lua` worked at the first try.
- `lde x rocks:busted` and `lde x rocks:luacheck` worked without installing anything first.
- `--memprof` pointed to the line which used 7.3 MB. The fix made it ten times less.
- Many error messages: the hint for `require`, the one about the missing C runtime for Windows, and those for what cannot be built for the web.

## What to do first

1. `lde add`, `remove` and `update` install at the end (1, 11).
2. `HEAD` in `fetch`, and both bugs of `superfast` (7, 8, 9). Whoever builds a server meets these on the first day.
3. The profile after `os.exit` (3), `.dll` for other targets (2), `luaL_getn` (5). All three look small.
4. busted in projects with an `lde.json` (4).
5. Docs: `require` with a tree of files, libraries of FFI packages, and `lye.json`.

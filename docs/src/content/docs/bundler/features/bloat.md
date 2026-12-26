---
title: Analyzing Bloat
order: 3
---

One of the most annoying experiences for a user is seeing a program be larger than feels warranted. Ie, 300mB "hello world" programs due to electron.

Hence, tooling for developers to identify what is making your programs larger is essential.

## `lde bloat`

This command compiles your project and gives you an interactive TUI showing graphical representation of what makes up the compiled binary, being your own code, your dependencies, and the luajit library itself.

## Basic usage

```sh
lde bloat
```

```
covered  162 B  1 Lua file

████████████████████████████████████████████████████████████

█ covered          162 B  100%  your code
    init.lua       162 B  100%
```

In a terminal, choose a dependency with the arrow keys, and press enter to see its files.

## JSON report

You can also get a JSON report of the bloat analysis, which is useful just for extracting pure data for llms or record keeping.

```sh
lde bloat --json
```

> [!NOTE]
> This will print to stdout. If you want to save it to a file, specify a path after `--json`, ie `lde bloat --json report.json`.

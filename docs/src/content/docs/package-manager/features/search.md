---
title: Searching Packages
order: 3
---

You can search for packages using `lde search`.

```bash
lde search <query>
```

This allows you to search both the [lde registry](/registry) and the luarocks registry simultaneously, weighing relevant results, and lde results, higher.

```
$ lde search json
json                    0.1.5      JSON(5) encoding and decoding for lde, backed by yyjson.
json-logic-lua          0.5.0-1    luarocks
json-lua                0.1-4      luarocks
```

Packages from luarocks have `luarocks` behind their version.

## Installing

When running `lde search` outside of a package, interacting with the TUI and pressing enter on a package will `lde install` it.

This is useful for searching for binary packages.

## Adding Dependencies

When running `lde search` inside a package, interacting with the TUI and pressing enter on a package will `lde add` it.

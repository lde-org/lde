---
title: LuaRocks
order: 1
---

[LuaRocks](https://luarocks.org) is supported out of the box by lde and 100% backwards compatibility is intended.

## Installing a luarocks package

Simply prepend `rocks:` to add a luarocks dependency the same way you would an lde dependency!

```sh
lde add rocks:luasocket
```

## Installing a luarocks tool

Same thing here!

```sh
lde install rocks:busted
```

## Rocks which need a library

Some rocks use a library of your system. If lde does not find it, say where it is:

```sh
OPENSSL_DIR=/opt/openssl lde add rocks:luasec
```

`OPENSSL_INCDIR` and `OPENSSL_LIBDIR` work as well, if the headers and the library are not in the same place.

## Rocks with C code

They run a compiler, so lde [asks you first](/docs/package-manager/features/build-scripts). In the `trusted` of your `lde.json`, such a rock is called `rocks:luasec`.

## Compatibility

If you have any issues with compatibility, please do [make an issue](https://github.com/lde-org/lde/issues).

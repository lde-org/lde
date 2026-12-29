---
title: Web Apps
order: 6
---

lde builds a package for the browser, native code included:

```sh
lde run --target web --watch                # build, serve and print what the app prints
lde compile --target web --outfile dist     # a directory of static files
```

Without `--outfile`, the directory is called `<name>-web`.

`lde run` serves the app on `http://localhost:8080`, for this machine only. With `--watch`,
open pages load again after a change of the app, its files, `lde.json`, `build.lua` or a dependency with a `path`. `--port` sets another port.

What `lde compile` makes can go on any web server. A server which compresses `app.wasm` and
`app.js` makes the download a lot smaller. A browser only allows WebGPU on `https` pages and on
`localhost`.

> [!WARNING]
> Support for the web is **experimental**.

## What runs

LuaJIT does not run in a browser. The app runs on [lunajit](https://github.com/lunajit/lunajit),
an interpreter compiled to WebAssembly which is compatible with LuaJIT 2.1, including the FFI
and callbacks. There is no JIT compiler: expect loops to be several times slower than on a
desktop.

A program which prints and ends shows its output on the page, once it has ended: while Lua runs,
the browser cannot draw, and a computation of a minute is a page which hangs for a minute. Its
`print` arrives in the console and in the terminal of `lde run` meanwhile. One with a window needs a main
loop which lets go of the browser once a frame, or nothing is drawn and the page hangs. The
event loop of `winit` does that by itself, so a program written with `winit`, `hood`,
`texter` or `wonderland` needs no changes. Its shaders do: `hood` takes WGSL on the web.

| On the web | |
| --- | --- |
| `jit.arch`, `jit.os` | `"wasm32"`, `"Other"` |
| Working directory | `/app`, with the files of the app |
| `HOME` | `/data`, which the browser keeps |
| `print`, `io.write`, `printf` | The console, and the terminal of `lde run`, as lines of UTF-8 text |
| `os.exit(code)`, errors | The app stops. An error is shown on the page |
| `arg`, `io.read` | Empty: there are no arguments, and standard input has ended |
| `os.execute`, `io.popen`, `fork`, threads | Fail |
| Sockets | Do not work. [`fetch`](https://github.com/lde-org/fetch) makes HTTP requests here, too |

## Files

The `web` section of `lde.json` names the page, and the files which the app opens at run time:

```json
{
  "web": {
    "title": "Example",
    "files": ["assets"]
  }
}
```

They keep their names: `assets/logo.png` of the package is `io.open("assets/logo.png", "rb")`
in the app. All of them are loaded before the app starts.

Files are in memory. What an app writes lasts until the page is closed, except for files in
`/data`: these are kept in the browser, for this address of the page and this browser. A file is
stored as soon as it is closed.

```lua
local path = (os.getenv("HOME") or ".") .. "/save.json"
```

## Installing it

Browsers can install a web app: it gets an icon and a window of its own. Give it an icon of at least
192x192 pixels, and serve it on an `https` page:

```json
{
  "web": {
    "title": "Example",
    "description": "An example",
    "icon": ["assets/icon-512.png", { "file": "assets/icon-round-512.png", "purpose": "maskable" }],
    "themeColor": "#101418",
    "backgroundColor": "#101418",
    "offline": true
  }
}
```

Icons are square PNG files, or SVG. A phone cuts a `maskable` one to the shape of its icons, so that one
fills the whole square, with all that matters in the middle.

| | |
| --- | --- |
| `title`, `shortName`, `description` | What the app is called and is |
| `icon` | One icon, or several |
| `themeColor` | The title bar |
| `backgroundColor` | The page until the app has drawn |
| `display` | `standalone` by default. `fullscreen`, `minimal-ui` or `browser` |
| `offline` | Whether it starts without a connection |
| `manifest` | Anything else for the [manifest](https://developer.mozilla.org/en-US/docs/Web/Progressive_web_apps/Manifest), such as `shortcuts` |

With `offline`, a browser keeps the app and starts it from there, also when it is not installed. It looks
for a new version in the background, and that is what starts the next time, or when the page is loaded
again. Without it, or once you remove it, browsers load the app from the server as ever. `lde run` never
keeps one, so you always see the last change.

## Input

The browser keeps shortcuts like Ctrl+R, Ctrl+T and Ctrl+W for itself, and the keys F1 to F12 do
what they do in the browser. Ctrl or ⌘ with A, D, F, G, O, P, S, Y or Z is for the app alone.

A program can only read the clipboard when the user pastes.

The browser opens a file dialog only shortly after a click. What the user picks can be read, and not written.
`winit` has the dialog, and downloads and links in `winit-web.files`.

On a phone and on many laptops, one pixel of the page is two or three of the screen. Window sizes
and pointer positions are in pixels of the screen: multiply sizes by `window.scale` of `winit`.

## Fonts

A program cannot read the fonts of the system. It brings its own, or uses the one that `wonderland` has:
that also lets the browser draw characters no font of the app has.

## Native code

Native code of the package and its dependencies is linked into the app. Build scripts need no
changes for this: a shared library made with `build:cc` works with `ffi.load` and `require` as
usual, and so do C modules from LuaRocks. lde downloads a compiler for WebAssembly the first time
a package has native code. A package without any needs none.

- A library must be built from source. A prebuilt one is left out, with a warning.
- Libraries of the system do not exist. A binding to one needs a build script which compiles it.
- All libraries share one set of names, as in other compiled programs. Two of them cannot both
  have a function called `init`: make it `static`, or give it a prefix.
- `EM_ASM` and `EM_JS` do not work.

## Code for one platform

The `web` feature flag is on, and `unix` and `linux` are not:

```json
"features": { "web": ["some-dep"], "linux": ["other-dep"] }
```

A module detects the web with `jit.arch == "wasm32"`, and `build.lua` with the flag:

```lua
local build = require("lde-build")

if build:feature("web") then
	-- ...
end
```

## JavaScript

`require("web")` reaches everything a page has. `web.window` is the one of JavaScript, and what comes from
it is used like in Lua:

```lua
local web = require("web")

web.window.document.title = "Example"
local canvas = web.window.document:getElementById("canvas")
canvas:addEventListener("click", function(event) print(event.clientX) end)
local url = web.new(web.window.URL, "https://example.com/some/page")
local response = web.window.fetch("data.json"):await()
```

The page has one element, `<canvas id="canvas">`, which fills it. Add others with `createElement`.

Numbers, strings, booleans, functions, `nil` and tables become what they are in JavaScript, and an
exception is an error. Everything else is an object, whose lists start at 0. `:await()` waits for a promise, and
lets go of the page meanwhile like `web.poll` does. In a worker, `web.window` has what there is in one, so no `document`.

This looks up every name when it is used, which takes about a microsecond. Declare what is called often
once, like a function of C. That is as fast as one:

```lua
local now = web.define("performance.now", {}, "double")
local getContext = web.define(".getContext", { "string" }, "object") -- A method: getContext(canvas, "2d")
local clamp = web.define("(x) => Math.min(Math.max(x, 0), 1)", { "double" }, "double")
```

| Type | In Lua |
| --- | --- |
| `int`, `uint`, `float`, `double` | A number |
| `int64` | A 64-bit integer, a `BigInt` in JavaScript |
| `bool`, `string` | The same |
| `object`, `function` | An object of the page, a table or a function. `nil` is `undefined` |
| `pointer` | Any pointer. JavaScript has its address |
| `void` | Returns nothing |

JavaScript written there can use the memory of the app: `memory.u8`, `i16`, `i32`, `f32` and `f64` are
typed arrays of all of it. Read them anew in each call, as they change when memory grows.
`memory.string(pointer, size)` makes a string, and `memory.alloc(size)` returns the address of new memory, which `ffi.C.free` frees.

There is also `host`, for a library which brings its own JavaScript:

| | |
| --- | --- |
| `host.isWorker` | Whether this is a worker |
| `host.page(source, args, transfer)` | Runs JavaScript on the page, also from a worker. `source` is a function. It is made once, and called with an `AbortSignal` for the end of the worker, then with `args` |
| `host.awake(f)` | A tab nobody sees has no frames, except while `f` returns `true` |
| `host.mount(path, files)` | Puts `File` objects at `path`, for Lua to read: a list of `[name, file]` |

A server which forbids `eval` with a `Content-Security-Policy` also forbids JavaScript as text.

## Without a window library

`require("web")` has what `winit` is made of:

```lua
local ffi = require("ffi")
local web = require("web")

while true do
	web.poll() -- Waits for the next frame.
	for name, event in web.events() do
		if name == "pointerdown" then print(event.x, event.y) end
		if name == "keydown" then print(ffi.string(event.key), ffi.string(event.text)) end -- "KeyA" and "a"
	end
	local width, height, scale = web.size() -- In pixels of the screen, and how many make up one of the page's.
	local milliseconds = web.now()
end
```

| Event | Fields |
| --- | --- |
| `pointerdown`, `pointermove`, `pointerup`, `pointercancel`, `pointerleave` | `x`, `y`, `button` (0 is left), `buttons`, `id` (of the finger), `device` (0 mouse, 1 touch, 2 pen) |
| `pointermotion` | `dx`, `dy` |
| `wheel` | `x`, `y`, `dx`, `dy` |
| `keydown`, `keyup` | `key` is the key on the keyboard, like `ArrowLeft` or `Space`. `text` is what it types. `repeated` is 1 while it is held |
| `resize` | `x`, `y`: the new size |
| `focus`, `blur`, `show`, `hide` | |

`mods` has shift (1), ctrl (2), alt (4) and meta (8). `event` is used again for the next one, so copy what you want to keep.

## Testing it

`lde test` runs on your machine and not in a browser. Keep what your app decides apart from what it draws, and test
that: a module without `require("web")` runs in both.

Both `web` and `webgpu` are taken: a package with one of these names is not found on the web.
`require("webgpu")` has the declarations of `webgpu.h`, for `ffi.C`.

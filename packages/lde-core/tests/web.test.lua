const test = require("lde-test")
const fs = require("fs")
const path = require("path")
const json = require("lde-core.base.json")
const page = require("lde-core.compile.web.page")
const project = require("tests.lib.project")

const PNG = "\137PNG\r\n\26\n" .. ("\0"):rep(8)

---@param size integer
---@return string
local function png(size)
	const bytes = string.char(0, 0, math.floor(size / 256), size % 256)
	return PNG .. bytes .. bytes
end

---@param name string
---@param config lde.webapp.Config
---@param isServed boolean?
---@return fun(file: string): string read
local function write(name, config, isServed)
	const package = project.write(name .. "-package", {
		["small.png"] = png(64), ["large.png"] = png(512), ["round.png"] = png(256), ["any.svg"] = "<svg></svg>",
		["wide.png"] = PNG .. "\0\0\0\1\0\0\0\2", ["text"] = "x",
	})
	const app = project.write(name, {
		["index.html"] = "<title>x</title>\n<body>", ["app.js"] = "js", ["app.wasm"] = "wasm", ["app.bundle"] = "bundle",
	})
	page.write(app, { dir = package, title = "My <App>", description = "Says \"hi\"" }, config, isServed)
	return file -> fs.read(path.join(app, file)) or ""
end

test.it("the page and its manifest say what the app is", function()
	const read = write("described", {
		icon = { "large.png", { file = "round.png", purpose = "maskable" }, "any.svg" }, themeColor = "#123",
		backgroundColor = "red", manifest = { categories = { "games" }, display = "fullscreen" },
	})
	const manifest = assert(json.decode(read("app.webmanifest")))
	test.match(manifest, { name = "My <App>", description = "Says \"hi\"", display = "fullscreen", theme_color = "#123" })
	const icons = manifest.icons --[[@as { src: string, sizes: string, purpose: string? }[] ]]
	test.match(assert(icons[1]), { src = "icon-512.png", sizes = "512x512" })
	test.match(assert(icons[2]), { src = "icon-maskable-256.png", purpose = "maskable" })
	test.match(assert(icons[3]), { src = "icon.svg", sizes = "any" })

	const html = read("index.html")
	test.includes(html, 'content="Says &quot;hi&quot;"')
	test.includes(html, '<link rel="apple-touch-icon" href="icon-maskable-256.png">')
	test.falsy(html:find('rel="icon" href="icon-maskable', 1, true))
	test.falsy(html:find("serviceWorker", 1, true))
	test.includes(read("sw.js"), "unregister()", "an earlier version may have left a worker")
end)

test.it("an app that is kept has a worker which knows its files, but not while it is developed", function()
	const read = write("kept", { offline = true })
	test.includes(read("index.html"), "serviceWorker")
	test.includes(read("sw.js"), "'app.wasm': '" .. require("util.sha256").sumhexa("wasm") .. "'")
	test.falsy(read("sw.js"):find("@FILES@", 1, true))
	test.includes(write("served", { offline = true }, true)("sw.js"), "unregister()")
end)

test.it("says what is wrong with an icon", function()
	const cases = {
		["has to be square"] = "wide.png", ["neither a PNG nor an SVG"] = "text", ["Could not read"] = "gone.png",
		["of an icon before it"] = { "large.png", "large.png" },
	} ---@type table<string, string | string[]>
	for message, icon in pairs(cases) do
		const isDone, err = pcall(write, "wrong", { icon = icon })
		test.falsy(isDone)
		test.includes(tostring(err), message)
	end
end)

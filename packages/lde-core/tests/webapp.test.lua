const test = require("lde-test")

const env = require("env")
const fs = require("fs")
const json = require("json")
const path = require("path")

const sha256 = require("lde-core.util.sha256")
const webapp = require("lde-core.package.webapp")

const PAGE = "<!DOCTYPE html>\n<title>App</title>\n<style>\n</style>\n"

--- The part of a PNG which says how large it is.
---@param width integer
---@param height integer
local function png(width, height)
	return "\137PNG\r\n\26\n\0\0\0\13IHDR\0\0" .. string.char(math.floor(width / 256), width % 256)
		.. "\0\0" .. string.char(math.floor(height / 256), height % 256) .. "\8\6\0\0\0"
end

--- A package with icons, and an app as `sea.Builder:compileWeb` leaves it.
---@return string app
---@return string package
local function makeApp()
	const root = path.join(env.tmpdir(), "lde-webapp-test-" .. (tostring({}):match("0x(%x+)") or os.time()))
	const app, package = path.join(root, "app"), path.join(root, "package")
	fs.mkdirAll(app)
	fs.mkdirAll(package)
	fs.write(path.join(app, "index.html"), PAGE)
	for _, name in ipairs({ "app.js", "app.wasm", "app.bundle" }) do fs.write(path.join(app, name), "content of " .. name) end
	fs.write(path.join(package, "512.png"), png(512, 512))
	fs.write(path.join(package, "round.png"), png(512, 512))
	fs.write(path.join(package, "wide.png"), png(512, 256))
	fs.write(path.join(package, "icon.svg"), "<svg/>")
	return app, package
end

---@param config lde.webapp.Config
---@param opts { isServed: boolean? }?
---@return fun(name: string): string? read
local function write(config, opts)
	const app, package = makeApp()
	webapp.write(app, { dir = package, title = 'A "<b>" & c', description = "Of the package" }, config, opts)
	return |name| -> fs.read(path.join(app, name))
end

test.it("webapp: the manifest has the names, the colors and the icons with their sizes", function()
	const read = write({
		shortName = "A",
		icon = { "512.png", { file = "round.png", purpose = "maskable" }, "icon.svg" },
		themeColor = "#123456",
		manifest = { categories = { "music" }, start_url = "./?app" },
	})
	const manifest = json.decode(assert(read("app.webmanifest"))) --[[@as table<string, any>]]
	test.equal(manifest.name, 'A "<b>" & c')
	test.equal(manifest.short_name, "A")
	test.equal(manifest.description, "Of the package")
	test.equal(manifest.display, "standalone")
	test.equal(manifest.theme_color, "#123456")
	test.equal(manifest.scope, "./")
	test.equal(manifest.categories[1], "music")
	test.equal(manifest.start_url, "./?app", "what the package says for the manifest is what counts")
	test.equal(#manifest.icons, 3)
	for index, expected in ipairs({
		{ "icon-512.png", "512x512", "image/png" }, { "icon-maskable-512.png", "512x512", "image/png", "maskable" },
		{ "icon.svg", "any", "image/svg+xml" },
	}) do
		const icon = manifest.icons[index]
		test.equal(icon.src, expected[1])
		test.equal(icon.sizes, expected[2])
		test.equal(icon.type, expected[3])
		test.equal(icon.purpose, expected[4])
		test.truthy(read(icon.src))
	end
end)

test.it("webapp: the page refers to what there is, and to nothing else", function()
	const plain = assert(write({})("index.html"))
	test.includes(plain, 'rel="manifest"')
	for _, absent in ipairs({ "icon", "theme-color", "serviceWorker", "background" }) do
		test.falsy(plain:find(absent, 1, true), absent)
	end
	const page = assert(write({
		icon = { "512.png", { file = "round.png", purpose = "maskable" } },
		description = 'Has "quotes"', backgroundColor = "#111", offline = true,
	})("index.html"))
	test.includes(page, 'content="Has &quot;quotes&quot;"')
	test.includes(page, '<link rel="icon" href="icon-512.png" type="image/png" sizes="512x512">')
	test.includes(page, '<link rel="apple-touch-icon" href="icon-maskable-512.png">')
	test.includes(page, "background:#111")
	test.includes(page, "register('sw.js'")
end)

test.it("webapp: an app that is kept has a worker which knows its files, and changes with them", function()
	const read = write({ offline = true })
	const worker = assert(read("sw.js"))
	for _, name in ipairs({ "index.html", "app.js", "app.wasm", "app.bundle" }) do
		test.includes(worker, ("'%s': '%s'"):format(name, sha256.sumhexa(assert(read(name)))))
	end
	test.falsy(worker:find("@%u+@"))
	test.equal(worker, write({ offline = true })("sw.js"), "the same app has the same one")
	test.notEqual(worker, write({ offline = true, themeColor = "#fff" })("sw.js"))
end)

test.it("webapp: a worker of an earlier version is removed if the app is not kept, or served by lde run", function()
	for _, read in ipairs({ write({}), write({ offline = true }, { isServed = true }) }) do
		test.includes(assert(read("sw.js")), "unregister()")
		test.falsy(assert(read("index.html")):find("serviceWorker", 1, true))
	end
end)

test.it("webapp: icons which cannot be used are errors", function()
	for icon, message in pairs({ ["wide.png"] = "square", ["missing.png"] = "missing.png" }) do
		const ok, err = pcall(write, { icon = icon })
		test.equal(ok, false)
		test.includes(tostring(type(err) == "table" and err.message or err), message)
	end
	test.equal(pcall(write, { icon = { "512.png", "round.png" } }), false, "two of one size and purpose")
end)

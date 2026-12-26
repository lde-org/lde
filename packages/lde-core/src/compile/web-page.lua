--- What makes a page an app that browsers install, and that opens without a connection: the
--- manifest, its icons and a service worker. They are written beside what `sea.Builder:compileWeb` made.

const fs = require("fs")
const json = require("json")
const path = require("path")
const console = require("lde-core.base.console")

const errors = require("lde-core.base.error")
const sha256 = require("util.sha256")

const webapp = {}

---@class lde.webapp.Icon
---@field file string # a PNG or an SVG, relative to the package
---@field purpose string? # "maskable": the system cuts it to its shape, so all that matters is in the middle

---@class lde.webapp.Config
---@field title string? # of the page, and the app's name
---@field shortName string? # where there is little room, such as under an icon
---@field description string? # defaults to that of the package
---@field files string[]? # files and directories the app opens at run time
---@field icon string|(string|lde.webapp.Icon)[]?
---@field themeColor string? # of the window's title bar
---@field backgroundColor string? # of the page until the app has drawn
---@field display string? # how an installed app looks: "standalone" unless this says otherwise
---@field offline boolean? # whether browsers keep the app, and start it without a connection
---@field manifest table<string, unknown>? # anything else for the manifest, as it is

--- What the page needs to run. All of it is of one build, or the app may not start.
const APP_FILES = { "index.html", "app.js", "app.wasm", "app.bundle" }

--- Icons smaller than this are not enough for browsers to offer to install an app.
const MIN_ICON = 192

--- Starts the app from what the browser kept. A new version is loaded in the background, whole and
--- checked, and is what starts the next time: a page never gets files of two of them.
const WORKER = [[
const FILES = @FILES@;
const scope = registration.scope, prefix = 'lde:' + scope + ':', current = prefix + '@VERSION@';
const types = { html: 'text/html', js: 'text/javascript', wasm: 'application/wasm' };
const ours = async () => (await caches.keys()).filter((name) => name.startsWith(prefix));

const load = async (name, hash) => {
  // What did not change since the last version is here already.
  for (const other of await ours()) {
    const kept = await (await caches.open(other)).match(scope + name);
    if (kept && kept.headers.get('x-hash') == hash) return kept;
  }
  const response = await fetch(name == 'index.html' ? scope : scope + name, { cache: 'no-cache' });
  if (!response.ok) throw Error(name + ': HTTP status ' + response.status);
  const body = await response.arrayBuffer();
  const digest = [...new Uint8Array(await crypto.subtle.digest('SHA-256', body))].map((b) => b.toString(16).padStart(2, '0')).join('');
  // Some hosts add to a page, and it works with any version. The rest is from another version if it differs:
  // this one is tried again later.
  if (digest != hash && name != 'index.html') throw Error(name + ' is not of this version');
  const type = types[name.split('.').pop()] || 'application/octet-stream';
  return new Response(body, { headers: { 'Content-Type': type, 'x-hash': digest } });
};

addEventListener('install', (event) => event.waitUntil((async () => {
  const names = Object.keys(FILES), files = await Promise.all(names.map((name) => load(name, FILES[name])));
  const cache = await caches.open(current);
  await Promise.all(names.map((name, i) => cache.put(scope + name, files[i])));
})()));
addEventListener('activate', (event) => event.waitUntil((async () => {
  for (const name of await ours()) if (name != current) await caches.delete(name);
})()));
addEventListener('message', (event) => { if (event.data == 'next') skipWaiting(); });

addEventListener('fetch', (event) => {
  const request = event.request, url = request.url.split(/[?#]/)[0], isPage = request.mode == 'navigate';
  const name = url == scope ? 'index.html' : url.slice(scope.length);
  if (request.method != 'GET' || !url.startsWith(scope) || !FILES[name]) return;
  event.respondWith((async () => {
    const next = registration.waiting;
    // The page is being loaded, so nothing runs that the new version could be taken from under.
    if (isPage && next && next.state == 'installed' && (await clients.matchAll()).length < 2) {
      next.postMessage('next');
      return new Response('', { headers: { 'Content-Type': 'text/html', Refresh: '0' } });
    }
    return await (await caches.open(current)).match(scope + name) || fetch(request);
  })());
});
]]

--- For an app that is not kept: a browser goes on with the worker of an earlier version until it gets
--- this one, which removes itself and what was kept.
const NO_WORKER = [[
addEventListener('install', () => skipWaiting());
addEventListener('activate', (event) => event.waitUntil((async () => {
  for (const name of await caches.keys()) if (name.startsWith('lde:' + registration.scope + ':')) await caches.delete(name);
  await registration.unregister();
})()));
]]

---@param text string
---@return string
local function escape(text)
	return (text:gsub('[&<>"]', { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }))
end

---@param file string
---@return string
local function read(file)
	const content = fs.read(file)
	if not content then errors.raise("Could not read file: " .. file) end ---@cast content -nil
	return content
end

---@param bytes string
---@param at integer
---@return integer
local function uint32(bytes, at)
	const a, b, c, d = bytes:byte(at, at + 3)
	return ((a * 256 + b) * 256 + c) * 256 + d
end

---@class lde.webapp.IconFile
---@field name string # beside the page
---@field content string
---@field size integer? # of its sides; an SVG has any
---@field type string
---@field purpose string?

--- The icons as the page has them. Their sizes are in the files.
---@param icons string|(string|lde.webapp.Icon)[]?
---@param dir string
---@return lde.webapp.IconFile[]
local function readIcons(icons, dir)
	if type(icons) == "string" then icons = { icons } end
	---@type lde.webapp.IconFile[]
	const found = {}
	---@type table<string, true>
	const names = {}
	for _, entry in ipairs(icons or {}) do
		const icon = type(entry) == "table" ? entry : { file = entry }
		const content = read(path.join(dir, icon.file))
		local size, extension, contentType = nil, "svg", "image/svg+xml"
		if content:sub(1, 8) == "\137PNG\r\n\26\n" then
			const width, height = uint32(content, 17), uint32(content, 21)
			if width ~= height then
				errors.raise(("web.icon: %s has to be square, but is %dx%d"):format(icon.file, width, height))
			end
			size, extension, contentType = width, "png", "image/png"
		elseif not content:find("<svg", 1, true) then
			errors.raise("web.icon: " .. icon.file .. " is neither a PNG nor an SVG")
		end
		const name = "icon" .. (icon.purpose and "-" .. icon.purpose:gsub("%W+", "-") or "")
			.. (size and "-" .. size or "") .. "." .. extension
		if names[name] then
			errors.raise("web.icon: " .. icon.file .. " has the size and purpose of an icon before it")
		end
		names[name] = true
		found[#found + 1] = { name = name, content = content, size = size, type = contentType, purpose = icon.purpose }
	end
	return found
end

---@param config lde.webapp.Config
---@param title string
---@param description string?
---@param icons lde.webapp.IconFile[]
---@return table<string, unknown>
local function makeManifest(config, title, description, icons)
	---@type table<string, unknown>
	const manifest = {
		name = title,
		short_name = config.shortName or title,
		description = config.description or description,
		start_url = "./",
		scope = "./",
		display = config.display or "standalone",
		theme_color = config.themeColor,
		background_color = config.backgroundColor,
	}
	if #icons > 0 then
		const list = {}
		for _, icon in ipairs(icons) do
			list[#list + 1] = {
				src = icon.name,
				sizes = icon.size ? icon.size .. "x" .. icon.size : "any",
				type = icon.type,
				purpose = icon.purpose,
			}
		end
		manifest.icons = list
	end
	for key, value in pairs(config.manifest or {}) do manifest[key] = value end
	return manifest
end

--- What the page says about itself.
---@param config lde.webapp.Config
---@param description string?
---@param icons lde.webapp.IconFile[]
---@param isOffline boolean
---@return string
local function makeHead(config, description, icons, isOffline)
	---@type string[]
	const head = { '<link rel="manifest" href="app.webmanifest">' }
	---@param format string
	---@param ... string
	local function put(format, ...)
		const values = { ... }
		for index, value in ipairs(values) do values[index] = escape(value) end
		head[#head + 1] = format:format(unpack(values))
	end
	if description then put('<meta name="description" content="%s">', description) end
	if config.themeColor then put('<meta name="theme-color" content="%s">', config.themeColor) end
	---@type lde.webapp.IconFile?
	local largest
	for _, icon in ipairs(icons) do
		if not icon.purpose or icon.purpose:find("any", 1, true) then
			put('<link rel="icon" href="%s" type="%s" sizes="%s">', icon.name, icon.type,
				icon.size ? icon.size .. "x" .. icon.size : "any")
		end
	end
	for _, icon in ipairs(icons) do
		-- An iPhone shows what is clear as black, and cuts an icon to its shape: one made for that is better.
		if icon.size and (not largest or (icon.purpose ~= nil and largest.purpose == nil)
				or (icon.purpose == largest.purpose and icon.size > largest.size)) then
			largest = icon
		end
	end
	if largest then put('<link rel="apple-touch-icon" href="%s">', largest.name) end
	if config.backgroundColor then
		if config.backgroundColor:find("[;{}<]") then errors.raise("web.backgroundColor is not a color") end
		put("<style>html,body{background:%s!important}</style>", config.backgroundColor)
	end
	if isOffline then
		-- After the app: it loads the same files again if they are not kept yet.
		head[#head + 1] = "<script>addEventListener('load', () => navigator.serviceWorker?.register('sw.js', { updateViaCache: 'none' })"
			.. ".catch((e) => console.warn('the app is not kept: ' + e)))</script>"
	end
	return table.concat(head, "\n") .. "\n"
end

--- Makes an app of a page.
---@param dir string # what `sea.Builder:compileWeb` returned
---@param package { dir: string, title: string, description: string? }
---@param config lde.webapp.Config
---@param opts { isServed: boolean? }? # isServed: a page of `lde run`, which is never kept: the next one is to be seen
function webapp.write(dir, package, config, opts)
	const isOffline = config.offline == true and not (opts and opts.isServed)
	const icons = readIcons(config.icon, package.dir)
	local isLarge = #icons == 0
	for _, icon in ipairs(icons) do
		isLarge = isLarge or not icon.size or icon.size >= MIN_ICON
		fs.write(path.join(dir, icon.name), icon.content)
	end
	if not isLarge then
		console.warning(("web.icon: browsers offer to install an app only if its icon is %dx%d or larger"):format(MIN_ICON, MIN_ICON))
	end

	const description = config.description or package.description
	fs.write(path.join(dir, "app.webmanifest"), json.encode(makeManifest(config, package.title, description, icons)))

	const page = path.join(dir, "index.html")
	const head = makeHead(config, description, icons, isOffline)
	const html, count = read(page):gsub("</title>\n", function(all) return all .. head end, 1)
	assert(count == 1, "the page has no title")
	fs.write(page, html)

	local worker = NO_WORKER
	if isOffline then
		---@type string[], string[]
		const files, hashes = {}, {}
		for index, name in ipairs(APP_FILES) do
			hashes[index] = sha256.sumhexa(read(path.join(dir, name)))
			files[index] = ("\n  '%s': '%s',"):format(name, hashes[index])
		end
		worker = WORKER:gsub("@(%u+)@", {
			FILES = "{" .. table.concat(files) .. "\n}",
			VERSION = sha256.sumhexa(table.concat(hashes)):sub(1, 16),
		})
	end
	fs.write(path.join(dir, "sw.js"), worker)
end

return webapp

--- Makes an app of a page, which browsers can install: with a manifest, icons and a service worker.
const fs = require("fs")
const path = require("path")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const icons = require("lde-core.compile.web.icons")
const json = require("lde-core.base.json")
const makeWorker = require("lde-core.compile.web.worker")

---@class lde.webapp.Config
---@field title string? # Of the page, and the name of the app.
---@field shortName string? # Where there is little room, such as under an icon.
---@field description string? # By default that of the package.
---@field files string[]? # Files and directories the app opens at run time.
---@field icon (string | (string | lde.webapp.Icon)[])?
---@field themeColor string? # Of the title bar.
---@field backgroundColor string? # Of the page until the app has drawn.
---@field display string? # How an installed app looks. By default "standalone".
---@field offline boolean? # Whether browsers keep the app, and start it without a connection.
---@field manifest table<string, unknown>? # Anything else for the manifest, as it is.

--- Browsers do not offer to install an app with smaller ones.
const MIN_ICON = 192

const ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;" }

const REGISTER = [[
<script>addEventListener('load', () => navigator.serviceWorker?.register('sw.js', { updateViaCache: 'none' }).catch((e) => console.warn('the app is not kept: ' + e)))</script>]]

const page = {}

---@param config lde.webapp.Config
---@param title string
---@param description string?
---@param list lde.webapp.IconFile[]
---@return table<string, unknown>
local function makeManifest(config, title, description, list)
	const manifest = {
		name = title, short_name = config.shortName or title, description = description,
		start_url = "./", scope = "./", display = config.display or "standalone",
		theme_color = config.themeColor, background_color = config.backgroundColor,
	} ---@type table<string, unknown>
	const shown = {} ---@type table<string, unknown>[]
	for index, icon in ipairs(list) do
		shown[index] = { src = icon.name, sizes = icon.sizes, type = icon.type, purpose = icon.purpose }
	end
	if #shown > 0 then manifest.icons = shown end
	for key, value in pairs(config.manifest or {}) do manifest[key] = value end
	return manifest
end

--- What the page says about itself.
---@param config lde.webapp.Config
---@param description string?
---@param list lde.webapp.IconFile[]
---@param isOffline boolean
---@return string
local function makeHead(config, description, list, isOffline)
	const lines = { '<link rel="manifest" href="app.webmanifest">' }
	---@param format string
	---@param ... string
	local function add(format, ...)
		const values = { ... }
		for index, value in ipairs(values) do values[index] = value:gsub('[&<>"]', ESCAPES) end
		lines[#lines + 1] = format:format(unpack(values))
	end
	if description then add('<meta name="description" content="%s">', description) end
	if config.themeColor then add('<meta name="theme-color" content="%s">', config.themeColor) end
	for _, icon in ipairs(list) do
		if not icon.purpose or icon.purpose:find("any", 1, true) then
			add('<link rel="icon" href="%s" type="%s" sizes="%s">', icon.name, icon.type, icon.sizes)
		end
	end
	const largest = icons.findLargest(list)
	if largest then add('<link rel="apple-touch-icon" href="%s">', largest.name) end
	const background = config.backgroundColor
	if background then
		if background:find("[;{}<]") then errors.raise("web.backgroundColor is not a color") end
		add("<style>html,body{background:%s!important}</style>", background)
	end
	-- After the app: it loads the same files again if they are not kept yet.
	if isOffline then lines[#lines + 1] = REGISTER end
	return table.concat(lines, "\n") .. "\n"
end

---@param list lde.webapp.IconFile[]
---@param dir string
local function writeIcons(list, dir)
	local isLarge = #list == 0
	for _, icon in ipairs(list) do
		isLarge = isLarge or not icon.size or icon.size >= MIN_ICON
		fs.write(path.join(dir, icon.name), icon.content)
	end
	if not isLarge then
		console.warning(("web.icon: browsers offer to install an app only if its icon is %dx%d or larger"):format(MIN_ICON, MIN_ICON))
	end
end

---@param dir string # What `sea` has made.
---@param about { dir: string, title: string, description: string? } # `dir` is that of the package.
---@param config lde.webapp.Config
---@param isServed boolean? # By `lde run`: it is never kept, as the next one is to be seen.
function page.write(dir, about, config, isServed)
	const isOffline = config.offline == true and not isServed
	const description = config.description or about.description
	const list = icons.read(config.icon, about.dir)
	writeIcons(list, dir)
	fs.write(path.join(dir, "app.webmanifest"), json.encode(makeManifest(config, about.title, description, list)))

	const file = path.join(dir, "index.html")
	const head = makeHead(config, description, list, isOffline)
	const html, count = assert(fs.read(file)):gsub("</title>\n", title -> title .. head, 1)
	assert(count == 1, "the page has no title")
	fs.write(file, html)
	-- It knows the hash of the page.
	fs.write(path.join(dir, "sw.js"), makeWorker(dir, isOffline))
end

return page

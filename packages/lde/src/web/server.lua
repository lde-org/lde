--- The web server of `lde run --target web`: it hands out the files of one app to browsers on
--- this machine, prints what the app prints, and tells the page to load again after a rebuild.

const ansi = require("ansi")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const json = require("lde-core.base.json")
const tcp = require("lde.web.tcp")

---@type table<string, string>
const CONTENT_TYPES = {
	html = "text/html; charset=utf-8",
	js = "text/javascript; charset=utf-8",
	wasm = "application/wasm",
	webmanifest = "application/manifest+json",
	png = "image/png",
	svg = "image/svg+xml",
}

--- How long the server waits for a request before it looks at the files again, in milliseconds.
const TICK = 150

--- Added to the page. What the app prints is sent in the order it was printed, and the page loads
--- again when the server says so, or when a new one took its place.
const PAGE_SCRIPT = [[
<script>
(() => {
  const queue = [];
  let sending = false;
  const send = async () => {
    if (sending) return;
    sending = true;
    while (queue.length) {
      try { await fetch('/.lde/print', { method: 'POST', body: JSON.stringify(queue.splice(0)) }); } catch (_) {}
    }
    sending = false;
  };
  for (const kind of ['log', 'warn', 'error']) {
    const show = console[kind];
    console[kind] = (...args) => {
      show(...args);
      queue.push([kind, args.map(String).join(' ')]);
      send();
    };
  }
  const events = new EventSource('/.lde/events');
  let wasLost = false;
  events.onmessage = () => location.reload();
  let bar;
  events.addEventListener('failed', (e) => {
    if (!bar) {
      bar = document.createElement('pre');
      bar.style.cssText = 'position:fixed;inset:auto 0 0 0;margin:0;padding:1em;z-index:1;white-space:pre-wrap;' +
        'font:14px/1.5 monospace;color:#fff;background:#a11';
      document.body.append(bar);
    }
    bar.textContent = 'This is the app before the last change. ' + JSON.parse(e.data);
  });
  events.onerror = () => { wasLost = true; };
  events.onopen = () => { if (wasLost) location.reload(); };
})();
</script>
]]

---@class lde.web.Connection
---@field handle lde.tcp.Handle
---@field received string

---@class lde.web.ServerOptions
---@field port integer
---@field isExact boolean # Whether the user named the port.
---@field dir string # With the files of the app.
---@field describe (fun(message: string): string)? # Puts the names of source files in an error message.

---@class lde.web.Server
---@field port integer
---@field private dir string
---@field private describe (fun(message: string): string)?
---@field private failure string? # Why there is no app of the last change.
---@field private listener lde.tcp.Handle
---@field private connections lde.web.Connection[]
---@field private pages lde.tcp.Handle[] # Open pages, which wait for word of a rebuild.
const Server = {}
Server.__index = Server

--- Opens a port of this machine only. A browser keeps the files of an app by its address, port
--- included, so it is the same one each time: another is only taken when that is in use.
---@param options lde.web.ServerOptions
---@return lde.web.Server
function Server.new(options)
	local err ---@type string?
	for port = options.port, options.isExact and options.port or options.port + 20 do
		local listener
		listener, err = tcp.listen(port)
		if listener then
			return setmetatable({
				port = port, dir = options.dir, describe = options.describe,
				listener = listener, connections = {}, pages = {},
			}, Server)
		end
	end
	errors.raise("Cannot open port " .. options.port .. ": " .. tostring(err))
end

---@param handle lde.tcp.Handle
---@param status string
---@param contentType string?
---@param body string?
---@param isHead boolean?
local function respond(handle, status, contentType, body, isHead)
	body = body or ""
	const head = "HTTP/1.1 " .. status .. "\r\nContent-Type: " .. (contentType or "text/plain")
		.. "\r\nContent-Length: " .. #body .. "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
	tcp.write(handle, isHead and head or head .. body)
	tcp.close(handle)
end

--- Prints what the app printed, in the colors of the browser's console.
---@private
---@param body string
function Server:printMessages(body)
	for _, message in ipairs(json.decode(body) or {}) do
		---@cast message { [1]: "log"|"warn"|"error", [2]: string }
		const kind = message[1]
		local text = tostring(message[2])
		if kind == "error" and self.describe then text = self.describe(text) end
		const out = kind == "log" and io.stdout or io.stderr
		out:write(kind == "log" and text or ansi.colorize(kind == "error" and "red" or "yellow", text), "\n")
		out:flush()
	end
end

---@private
---@param handle lde.tcp.Handle
---@param target string
---@param isHead boolean
function Server:sendFile(handle, target, isHead)
	const name = target == "/" and "index.html" or target:sub(2)
	-- All files of an app are in one directory, and have names without anything to decode.
	const content = not name:find("[/\\]") and fs.read(path.join(self.dir, name)) or nil
	if not content then return respond(handle, "404 Not Found", "text/plain", "not found", isHead) end
	const page = name == "index.html" and content:gsub("<title>", || -> PAGE_SCRIPT .. "<title>", 1)
	respond(handle, "200 OK", CONTENT_TYPES[name:match("[^.]+$") or ""] or "application/octet-stream", page or content, isHead)
end

--- The connection stays open, so that the page can be told about a rebuild.
---@private
---@param handle lde.tcp.Handle
function Server:addPage(handle)
	tcp.write(handle, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\n:\n\n")
	self.pages[#self.pages + 1] = handle
	if self.failure then self:sendFailure(handle) end
end

---@private
---@param handle lde.tcp.Handle
---@param method string
---@param target string
---@param body string
function Server:answer(handle, method, target, body)
	if target == "/.lde/print" and method == "POST" then
		self:printMessages(body)
		respond(handle, "200 OK")
	elseif target == "/.lde/events" then
		self:addPage(handle)
	elseif method == "GET" or method == "HEAD" then
		self:sendFile(handle, target, method == "HEAD")
	else
		respond(handle, "405 Method Not Allowed")
	end
end

--- Takes what a browser sent. Answers once the request is complete.
---@private
---@param connection lde.web.Connection
---@return boolean isDone
function Server:receive(connection)
	const handle = connection.handle
	const data = tcp.read(handle)
	if not data then
		tcp.close(handle)
		return true
	end
	connection.received ..= data

	const head, bodyAt = connection.received:match("^(.-)\r\n\r\n()")
	if not head then return false end
	const length = tonumber(head:lower():match("\r\ncontent%-length:%s*(%d+)")) or 0
	if #connection.received - bodyAt + 1 < length then return false end
	const method, target = head:match("^(%u+) ([^ ?]+)")
	if method and target then
		self:answer(handle, method, target, connection.received:sub(bodyAt))
	else
		respond(handle, "400 Bad Request")
	end
	return true
end

--- Handles requests for a moment.
function Server:poll()
	const connections = self.connections
	const handles = { self.listener }
	for index, connection in ipairs(connections) do handles[index + 1] = connection.handle end
	const ready = tcp.poll(handles, TICK)
	-- From the end, so that those which are done can be taken out.
	for at = #ready, 1, -1 do
		const index = assert(ready[at])
		if index > 1 then
			if self:receive(assert(connections[index - 1])) then table.remove(connections, index - 1) end
			continue
		end
		const handle = tcp.accept(self.listener)
		if handle then connections[#connections + 1] = { handle = handle, received = "" } end
	end
end

---@private
---@param handle lde.tcp.Handle
function Server:sendFailure(handle)
	tcp.write(handle, "event: failed\ndata: " .. json.encode(self.failure):gsub("\n", "") .. "\n\n")
end

--- Tells the open pages, and those opened from now on, that they show an app which is out of date.
---@param message string
function Server:fail(message)
	self.failure = message
	for _, handle in ipairs(self.pages) do self:sendFailure(handle) end
end

--- Tells the open pages to load the app again.
function Server:reload()
	self.failure = nil
	for _, handle in ipairs(self.pages) do
		tcp.write(handle, "data: reload\n\n")
		tcp.close(handle)
	end
	self.pages = {}
end

return Server

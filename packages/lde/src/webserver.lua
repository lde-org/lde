--- The web server of `lde run --target web`: it hands out the files of one app to browsers on
--- this machine, prints what the app prints, and tells the page to load again after a rebuild.

const ansi = require("ansi")
const fs = require("fs")
const path = require("path")

const errors = require("lde-core.base.error")
const tcp = require("lde.util.tcp")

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

---@class lde.webserver.Connection
---@field handle lde.tcp.Handle
---@field received string

---@class lde.webserver.Server
---@field port integer
---@field dir string
---@field describe (fun(message: string): string)? # Puts the names of source files in an error message.
---@field private failure string? # Why there is no app of the last change.
---@field private listener lde.tcp.Handle
---@field private connections lde.webserver.Connection[]
---@field private pages lde.tcp.Handle[] # Open pages, which wait for word of a rebuild.
const Server = {}
Server.__index = Server

--- Opens a port of this machine only. A browser keeps the files of an app by its address, port
--- included, so it is the same one each time: another is only taken when that is in use.
---@param port integer
---@param isExact boolean # Whether the user named the port.
---@return lde.webserver.Server
function Server.new(port, isExact)
	local err
	for candidate = port, isExact and port or port + 20 do
		local listener
		listener, err = tcp.listen(candidate)
		if listener then
			return setmetatable({ port = candidate, dir = "", listener = listener, connections = {}, pages = {} }, Server)
		end
	end
	errors.raise("Cannot open port " .. port .. ": " .. tostring(err))
end

---@param handle lde.tcp.Handle
---@param status string
---@param contentType string
---@param body string
---@param isHead boolean?
function Server:respond(handle, status, contentType, body, isHead)
	const head = "HTTP/1.1 " .. status .. "\r\nContent-Type: " .. contentType .. "\r\nContent-Length: " .. #body
		.. "\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
	tcp.write(handle, isHead and head or head .. body)
	tcp.close(handle)
end

--- Prints what the app printed, in the colours of the browser's console.
---@param body string
function Server:printMessages(body)
	const ok, messages = pcall(require("json").decode, body)
	if not ok or type(messages) ~= "table" then return end
	for _, message in ipairs(messages) do
		const kind = message[1]
		local text = tostring(message[2])
		if kind == "error" and self.describe then text = self.describe(text) end
		const out = kind == "log" and io.stdout or io.stderr
		out:write(kind == "log" and text or ansi.colorize(kind == "error" and "red" or "yellow", text), "\n")
		out:flush()
	end
end

---@param handle lde.tcp.Handle
---@param method string
---@param target string
---@param body string
---@return boolean isKept # Whether the connection stays open.
function Server:answer(handle, method, target, body)
	const name = target -- The files of an app have names without anything to decode.
	if name == "/.lde/print" and method == "POST" then
		self:printMessages(body)
		self:respond(handle, "200 OK", "text/plain", "")
		return false
	elseif name == "/.lde/events" then
		tcp.write(handle, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\n:\n\n")
		self.pages[#self.pages + 1] = handle
		if self.failure then self:sendFailure(handle) end
		return true
	elseif method ~= "GET" and method ~= "HEAD" then
		self:respond(handle, "405 Method Not Allowed", "text/plain", "")
		return false
	end

	const file = name == "/" and "index.html" or name:sub(2)
	-- All files of an app are in one directory.
	const content = not file:find("[/\\]") and fs.read(path.join(self.dir, file)) or nil
	if not content then
		self:respond(handle, "404 Not Found", "text/plain", "not found", method == "HEAD")
		return false
	end
	const extension = file:match("[^.]+$") or ""
	self:respond(handle, "200 OK", CONTENT_TYPES[extension] or "application/octet-stream",
		file == "index.html" and (content:gsub("<title>", function() return PAGE_SCRIPT .. "<title>" end, 1)) or content,
		method == "HEAD")
	return false
end

--- Takes what a browser sent. Answers once the request is complete.
---@param connection lde.webserver.Connection
---@return boolean isDone
function Server:receive(connection)
	const handle = connection.handle
	const data = tcp.read(handle)
	if not data then
		tcp.close(handle)
		return true
	end
	connection.received = connection.received .. data

	const head, bodyAt = connection.received:match("^(.-)\r\n\r\n()")
	if not head then return false end
	const length = tonumber(head:lower():match("\r\ncontent%-length:%s*(%d+)")) or 0
	if #connection.received - bodyAt + 1 < length then return false end
	const method, target = head:match("^(%u+) ([^ ?]+)")
	if method and target then
		self:answer(handle, method, target, connection.received:sub(bodyAt))
	else
		self:respond(handle, "400 Bad Request", "text/plain", "")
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
		if index == 1 then
			const handle = tcp.accept(self.listener)
			if handle then
				connections[#connections + 1] = { handle = handle, received = "" }
			end
		elseif self:receive(assert(connections[index - 1])) then
			table.remove(connections, index - 1)
		end
	end
end

---@private
---@param handle lde.tcp.Handle
function Server:sendFailure(handle)
	tcp.write(handle, "event: failed\ndata: " .. require("json").encode(self.failure):gsub("\n", "") .. "\n\n")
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

const test = require("lde-test")

const env = require("env")
const ffi = require("ffi")
const fs = require("fs")
const path = require("path")

const Server = require("lde.webserver")
const tcp = require("lde.util.tcp")

const dir = path.join(env.tmpdir(), "lde-webserver-tests")
fs.rmdir(dir)
fs.mkdir(dir)
fs.write(path.join(dir, "index.html"), "<head><title>App</title></head>")
fs.write(path.join(dir, "app.wasm"), ("\0asm"):rep(200000))

ffi.cdef [[ int lde_test_connect(lde_tcp_handle socket, const lde_tcp_address *address, int size) __asm__("connect"); ]]
const C = jit.os == "Windows" and ffi.load("ws2_32") or ffi.C

--- What a browser does. The server is in this process, so it gets its turns in between.
---@param server lde.webserver.Server
---@param ... string # The request, in the pieces it arrives in.
---@return string
local function request(server, ...)
	const handle = C.lde_tcp_socket(2, 1, 0)
	const address = ffi.new("lde_tcp_address")
	address.family = (jit.os == "Linux" or jit.os == "Windows") and 2 or bit.bor(16, bit.lshift(2, 8))
	address.port = bit.bor(bit.lshift(bit.band(server.port, 255), 8), bit.rshift(server.port, 8))
	address.address[0], address.address[3] = 127, 1
	test.equal(C.lde_test_connect(handle, address, ffi.sizeof(address)), 0)
	for _, piece in ipairs({ ... }) do
		test.truthy(tcp.write(handle, piece))
		server:poll()
		server:poll()
	end
	server:reload() -- Closes the connections which stay open.
	local answer = ""
	while true do
		const data = tcp.read(handle)
		if not data then break end
		answer = answer .. data
	end
	tcp.close(handle)
	return answer
end

const server = Server.new(18231, false)
server.dir = dir

test.it("web server: answers with the page, and with its own script in it", function()
	const answer = request(server, "GET / HTTP/1.1\r\nHost: x\r\n\r\n")
	test.includes(answer, "HTTP/1.1 200 OK", answer)
	test.includes(answer, "text/html", answer)
	test.includes(answer, "/.lde/events", answer)
	test.includes(answer, "<title>App</title>", answer)
end)

test.it("web server: a request may arrive in pieces", function()
	const answer = request(server, "GET /index.ht", "ml?x=1 HTTP/1.1\r\n", "\r\n")
	test.includes(answer, "HTTP/1.1 200 OK", answer)
end)

test.it("web server: only files of the app are there", function()
	for _, target in ipairs({ "/nothing", "/../lde.json", "/..\\lde.json", "/%2e%2e/lde.json", "//etc/passwd" }) do
		test.includes(request(server, "GET " .. target .. " HTTP/1.1\r\n\r\n"), "HTTP/1.1 404")
	end
	test.includes(request(server, "nonsense\r\n\r\n"), "HTTP/1.1 400")
	test.includes(request(server, "PUT / HTTP/1.1\r\n\r\n"), "HTTP/1.1 405")
end)

test.it("web server: pages are told when a build fails", function()
	server:fail("line 1:\nbroken")
	const answer = request(server, "GET /.lde/events HTTP/1.1\r\n\r\n")
	test.includes(answer, "event: failed\ndata: \"line 1:\\nbroken\"\n\n")
end)

test.it("web server: a port in use is not taken twice", function()
	const other = Server.new(server.port, false)
	test.notEqual(other.port, server.port)
	test.equal(pcall(Server.new, server.port, true), false)
end)

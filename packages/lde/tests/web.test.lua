const test = require("lde-test")

const ffi = require("ffi")
const json = require("lde-core.base.json")
const project = require("tests.lib.project")

const Server = require("lde.web.server")
const tcp = require("lde.web.tcp")

const dir = project.write("app", {
	["index.html"] = "<head><title>App</title></head>", ["app.wasm"] = ("\0asm"):rep(200000),
})

ffi.cdef [[ int lde_test_connect(lde_tcp_handle socket, const lde_tcp_address *address, int size) __asm__("connect"); ]]
const C = jit.os == "Windows" and ffi.load("ws2_32") or ffi.C

--- What a browser does. The server is in this process, so it gets its turns in between.
---@param server lde.web.Server
---@param ... string # The request, in the pieces it arrives in.
---@return string
local function request(server, ...)
	const handle = C.lde_tcp_socket(2, 1, 0)
	const address = ffi.typeof("lde_tcp_address")()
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

---@param message string
---@return lde.ErrorDescription
local function describe(message)
	if message ~= "broken" then return { message = message } end
	return { message = "it is broken", place = "src/init.lua:3", snippet = "\27[90m3 │\27[0m work()\n" }
end

const server = Server.new({ port = 18231, isExact = false, dir = dir, describe = describe })

test.it("answers with the page, and with its own script in it", function()
	const answer = request(server, "GET / HTTP/1.1\r\nHost: x\r\n\r\n")
	test.includes(answer, "HTTP/1.1 200 OK", answer)
	test.includes(answer, "text/html", answer)
	test.includes(answer, "/.lde/events", answer)
	test.includes(answer, "<title>App</title>", answer)
end)

test.it("a request may arrive in pieces", function()
	const answer = request(server, "GET /index.ht", "ml?x=1 HTTP/1.1\r\n", "\r\n")
	test.includes(answer, "HTTP/1.1 200 OK", answer)
end)

test.it("only files of the app are there", function()
	for _, target in ipairs({ "/nothing", "/../lde.json", "/..\\lde.json", "/%2e%2e/lde.json", "//etc/passwd" }) do
		test.includes(request(server, "GET " .. target .. " HTTP/1.1\r\n\r\n"), "HTTP/1.1 404")
	end
	test.includes(request(server, "nonsense\r\n\r\n"), "HTTP/1.1 400")
	test.includes(request(server, "PUT / HTTP/1.1\r\n\r\n"), "HTTP/1.1 405")
end)

test.it("the page gets to know more about an error than it knew", function()
	const body = '[["log","hello"],["error","something else"],["error","broken"]]'
	const answer = request(server, "POST /.lde/print HTTP/1.1\r\nContent-Length: " .. #body .. "\r\n\r\n" .. body)
	const failures = json.decode('{"list":' .. (answer:match("\r\n\r\n(.*)$") or "") .. "}")?.list --[[@as table<string, string>[]?]]
	test.equal(#assert(failures), 1)
	test.match(assert(assert(failures)[1]), { raw = "broken", message = "it is broken", place = "src/init.lua:3", snippet = "3 │ work()\n" })
end)

test.it("pages are told when a build fails", function()
	server:fail("line 1:\nbroken")
	const answer = request(server, "GET /.lde/events HTTP/1.1\r\n\r\n")
	test.includes(answer, "event: failed\ndata: \"line 1:\\nbroken\"\n\n")
end)

test.it("a port in use is not taken twice", function()
	const other = Server.new({ port = server.port, isExact = false, dir = dir, describe = describe })
	test.notEqual(other.port, server.port)
	test.equal(pcall(Server.new, { port = server.port, isExact = true, dir = dir, describe = describe }), false)
end)

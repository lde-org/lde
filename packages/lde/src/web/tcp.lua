--- As much of TCP as a web server for this machine needs. The `socket` package cannot be used in lde: it
--- declares structs which lde's other packages declare, too, and those can only be declared once. Here
--- everything has a name of its own.

const ffi = require("ffi")

const isWindows = jit.os == "Windows"
const isLinux = jit.os == "Linux"

ffi.cdef [[
	typedef struct { uint16_t family, port; uint8_t address[4]; char zero[8]; } lde_tcp_address;
]]

local C = ffi.C
if isWindows then
	ffi.cdef [[
		typedef uintptr_t lde_tcp_handle;
		typedef struct { lde_tcp_handle socket; short events, happened; } lde_tcp_poll_entry;
		int WSAStartup(unsigned short version, void *data);
		lde_tcp_handle lde_tcp_socket(int family, int type, int protocol) __asm__("socket");
		int lde_tcp_bind(lde_tcp_handle socket, const lde_tcp_address *address, int size) __asm__("bind");
		int lde_tcp_listen(lde_tcp_handle socket, int backlog) __asm__("listen");
		lde_tcp_handle lde_tcp_accept(lde_tcp_handle socket, void *address, void *size) __asm__("accept");
		int lde_tcp_recv(lde_tcp_handle socket, char *data, int size, int flags) __asm__("recv");
		int lde_tcp_send(lde_tcp_handle socket, const char *data, int size, int flags) __asm__("send");
		int lde_tcp_close(lde_tcp_handle socket) __asm__("closesocket");
		int lde_tcp_setsockopt(lde_tcp_handle socket, int level, int name, const void *value, int size) __asm__("setsockopt");
		int lde_tcp_poll(lde_tcp_poll_entry *entries, unsigned long count, int timeout) __asm__("WSAPoll");
		int WSAGetLastError(void);
	]]
	C = ffi.load("ws2_32")
	C.WSAStartup(0x0202, ffi.typeof("char[512]")())
else
	-- The type of the count is `unsigned long` in Linux and `unsigned int` elsewhere.
	ffi.cdef([[
		typedef int lde_tcp_handle;
		typedef struct { lde_tcp_handle socket; short events, happened; } lde_tcp_poll_entry;
		lde_tcp_handle lde_tcp_socket(int family, int type, int protocol) __asm__("socket");
		int lde_tcp_bind(lde_tcp_handle socket, const lde_tcp_address *address, unsigned int size) __asm__("bind");
		int lde_tcp_listen(lde_tcp_handle socket, int backlog) __asm__("listen");
		lde_tcp_handle lde_tcp_accept(lde_tcp_handle socket, void *address, void *size) __asm__("accept");
		intptr_t lde_tcp_recv(lde_tcp_handle socket, char *data, size_t size, int flags) __asm__("recv");
		intptr_t lde_tcp_send(lde_tcp_handle socket, const char *data, size_t size, int flags) __asm__("send");
		int lde_tcp_close(lde_tcp_handle socket) __asm__("close");
		int lde_tcp_setsockopt(lde_tcp_handle socket, int level, int name, const void *value, unsigned int size) __asm__("setsockopt");
		int lde_tcp_poll(lde_tcp_poll_entry *entries, unsigned ]] .. (isLinux and "long" or "int") .. [[ count, int timeout) __asm__("poll");
		char *lde_tcp_strerror(int number) __asm__("strerror");
	]])
end

const AF_INET, SOCK_STREAM = 2, 1
const SOL_SOCKET = isLinux and 1 or 0xffff
const SO_REUSEADDR = isLinux and 2 or 4
const SO_NOSIGPIPE = 0x1022 -- Of macOS.
-- Writing to a connection which the other side closed must not end lde.
const MSG_NOSIGNAL = jit.os == "Linux" and 0x4000 or jit.os == "BSD" and 0x20000 or 0
const POLLIN = isWindows and 0x100 or 1

---@class lde.tcp.Handle: ffi.cnum*

const CHUNK = 65536
const chunk = ffi.typeof("char[?]")(CHUNK)
const enabled = ffi.typeof("int[1]")(1)
const Address = ffi.typeof("lde_tcp_address")
const PollEntries = ffi.typeof("lde_tcp_poll_entry[?]")

const tcp = {}

---@param handle lde.tcp.Handle
local function isValid(handle)
	-- INVALID_SOCKET is the largest number.
	return isWindows and handle ~= ffi.cast("lde_tcp_handle", -1) or not isWindows and handle --[[@as number]] >= 0
end

--- Listens on a port of this machine, which others cannot reach.
---@param port integer
---@return lde.tcp.Handle?
---@return string? err
function tcp.listen(port)
	const handle = C.lde_tcp_socket(AF_INET, SOCK_STREAM, 0) --[[@as lde.tcp.Handle]]
	if not isValid(handle) then return nil, "no socket" end
	-- Without this the port is taken for a minute after the last server on it. On Windows, where it is not,
	-- it would let two servers have the same port.
	if not isWindows then C.lde_tcp_setsockopt(handle, SOL_SOCKET, SO_REUSEADDR, enabled, 4) end

	const address = Address()
	-- The first byte is the size of the struct in the BSDs, and in macOS.
	address.family = (isWindows or isLinux) and AF_INET or 16 | (AF_INET << 8)
	address.port = ((port & 255) << 8) | (port >> 8)
	address.address[0], address.address[3] = 127, 1
	if C.lde_tcp_bind(handle, address, ffi.sizeof(address)) ~= 0 or C.lde_tcp_listen(handle, 64) ~= 0 then
		const number = isWindows and tonumber(C.WSAGetLastError()) or ffi.errno()
		C.lde_tcp_close(handle)
		return nil, isWindows and "error " .. number or ffi.string(C.lde_tcp_strerror(number))
	end
	return handle
end

---@param handle lde.tcp.Handle
---@return lde.tcp.Handle?
function tcp.accept(handle)
	const accepted = C.lde_tcp_accept(handle, nil, nil) --[[@as lde.tcp.Handle]]
	if not isValid(accepted) then return nil end
	if jit.os == "OSX" then C.lde_tcp_setsockopt(accepted, SOL_SOCKET, SO_NOSIGPIPE, enabled, 4) end
	return accepted
end

--- What has arrived; waits for it if there is nothing.
---@param handle lde.tcp.Handle
---@return string? data # Nothing if the connection is closed.
function tcp.read(handle)
	const count = tonumber(C.lde_tcp_recv(handle, chunk, CHUNK, 0)) --[[@as number]]
	return count > 0 and ffi.string(chunk, count) or nil
end

---@param handle lde.tcp.Handle
---@param data string
---@return boolean ok # False if the other side closed the connection.
function tcp.write(handle, data)
	const bytes = ffi.cast("const char *", data) --[[@as ffi.ptr<ffi.char>]]
	local sent = 0
	while sent < #data do
		const count = tonumber(C.lde_tcp_send(handle, bytes + sent, #data - sent, MSG_NOSIGNAL)) or 0
		if count <= 0 then return false end
		sent += count
	end
	return true
end

---@param handle lde.tcp.Handle
function tcp.close(handle)
	C.lde_tcp_close(handle)
end

--- Waits until one of the connections has something to read, or somebody to accept.
---@param handles lde.tcp.Handle[]
---@param timeout integer # In milliseconds.
---@return integer[] indices # In ascending order.
function tcp.poll(handles, timeout)
	const entries = PollEntries(#handles)
	for index, handle in ipairs(handles) do
		entries[index - 1].socket = handle
		entries[index - 1].events = POLLIN
	end
	---@type integer[]
	const ready = {}
	if C.lde_tcp_poll(entries, #handles, timeout) > 0 then
		for index = 1, #handles do
			if entries[index - 1].happened ~= 0 then ready[#ready + 1] = index end
		end
	end
	return ready
end

return tcp

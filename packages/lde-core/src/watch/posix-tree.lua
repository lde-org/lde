--- Finds what a process has started, and what that has started. A process group would be simpler, but one in the background
--- cannot read from the terminal, and does not hear of ctrl+c.
const ffi = require("ffi")
const fs = require("fs")

ffi.cdef([[
	int lde_watch_kill(int process, int signal) __asm__("kill");
	int lde_watch_list(uint32_t kind, uint32_t of, void *into, int size) __asm__("proc_listpids");
	int lde_watch_ask(const int *name, unsigned int length, void *into, size_t *size, const void *value, size_t valueSize) __asm__("sysctl");
]])

const TERMINATE, KILL = 15, 9

---@class lde.watch.PosixTree: lde.watch.Tree
---@field private root integer
---@field private known integer[] # When it was asked to stop. One whose parent is gone cannot be found any more.
local Tree = {}
Tree.__index = Tree

---@param child process.Child
---@return lde.watch.PosixTree
function Tree.of(child) return setmetatable({ root = child.pid, known = {} }, Tree) end

---@alias lde.watch.Children table<integer, integer[]> # By parent.

---@param children lde.watch.Children
---@param id integer?
---@param parent integer?
local function add(children, id, parent)
	if not id or not parent then return end
	const list = children[parent] or {} ---@type integer[]
	list[#list + 1] = id
	children[parent] = list
end

---@return lde.watch.Children
local function readLinux()
	const children = {} ---@type lde.watch.Children
	for entry in fs.readdir("/proc") or || -> nil do
		const file = entry.name:find("^%d+$") and io.open("/proc/" .. entry.name .. "/stat")
		if file then
			-- "12 (name) S 1": the name may have spaces and parentheses.
			add(children, tonumber(entry.name), tonumber((file:read("*a") or ""):match("^.*%) %S (%d+)")))
			file:close()
		end
	end
	return children
end

const KERNEL, PROCESSES, WITHOUT_THREADS = 1, 14, 8
--- In what FreeBSD tells about a process: the size of it all comes first, so that it can grow.
const ID_AT, PARENT_AT = 72, 76

---@return lde.watch.Children
local function readFreebsd()
	const children = {} ---@type lde.watch.Children
	const name, size = ffi.new("int[3]", KERNEL, PROCESSES, WITHOUT_THREADS), ffi.new("size_t[1]")
	if ffi.C.lde_watch_ask(name, 3, nil, size, nil, 0) ~= 0 then return children end
	-- Some may start until it is asked again. The system adds room for them.
	const all = ffi.new("uint8_t[?]", size[0])
	if ffi.C.lde_watch_ask(name, 3, all, size, nil, 0) ~= 0 then return children end
	---@param offset integer
	---@return integer
	const at = offset -> ffi.cast("const int *", all + offset)[0]
	local offset = 0
	while offset < tonumber(size[0]) do
		add(children, at(offset + ID_AT), at(offset + PARENT_AT))
		offset += at(offset)
	end
	return children
end

const BY_PARENT, MOST_CHILDREN = 6, 4096

--- macOS tells the children of one process.
---@param parent integer
---@return integer[]
local function askMacos(parent)
	const ids, children = ffi.new("int[?]", MOST_CHILDREN), {} ---@type ffi.array<ffi.int>, integer[]
	const bytes = ffi.C.lde_watch_list(BY_PARENT, parent, ids, MOST_CHILDREN * 4)
	for index = 0, bytes / 4 - 1 do
		if ids[index] > 0 then children[#children + 1] = ids[index] end
	end
	return children
end

---@param isForced boolean
function Tree:stop(isForced)
	if not isForced then
		const all = jit.os == "Linux" and readLinux() or jit.os ~= "OSX" and readFreebsd() or nil
		const found = { self.root } ---@type integer[]
		local index = 1
		while found[index] do
			const parent = assert(found[index])
			for _, id in ipairs(all and all[parent] or not all and askMacos(parent) or {}) do found[#found + 1] = id end
			index += 1
		end
		self.known = found
	end
	for _, id in ipairs(self.known) do ffi.C.lde_watch_kill(id, isForced and KILL or TERMINATE) end
end

return Tree

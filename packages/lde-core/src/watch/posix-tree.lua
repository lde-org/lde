--- Finds what a process has started, and what that has started. A process group would be simpler, but one in the background
--- cannot read from the terminal, and does not hear of ctrl+c.
const ffi = require("ffi")
const fs = require("fs")
const process = require("process")

ffi.cdef([[ int lde_watch_kill(int process, int signal) __asm__("kill"); ]])

const TERMINATE, KILL = 15, 9

---@class lde.watch.PosixTree: lde.watch.Tree
---@field private root integer
---@field private known integer[] # When it was asked to stop. One whose parent is gone cannot be found any more.
local Tree = {}
Tree.__index = Tree

---@param child process.Child
---@return lde.watch.PosixTree
function Tree.of(child) return setmetatable({ root = child.pid, known = {} }, Tree) end

---@return table<integer, integer[]> # By parent.
local function readProcesses()
	const children = {} ---@type table<integer, integer[]>
	---@param id string?
	---@param parent string?
	local function add(id, parent)
		const from, to = tonumber(parent), tonumber(id)
		if not from or not to then return end
		const list = children[from] or {}
		list[#list + 1] = to
		children[from] = list
	end
	if jit.os == "Linux" then
		-- Small containers have no `ps`.
		for entry in fs.readdir("/proc") or || -> nil do
			const file = entry.name:find("^%d+$") and io.open("/proc/" .. entry.name .. "/stat")
			if file then
				-- "12 (name) S 1": the name may have spaces and parentheses.
				add(entry.name, (file:read("*a") or ""):match("^.*%) %S (%d+)"))
				file:close()
			end
		end
		return children
	end
	const _, output = process.exec("ps", { "-A", "-o", "pid=,ppid=" })
	for id, parent in (output or ""):gmatch("(%d+)%s+(%d+)") do add(id, parent) end
	return children
end

---@param isForced boolean
function Tree:stop(isForced)
	if not isForced then
		const children = readProcesses()
		const found = { self.root } ---@type integer[]
		local index = 1
		while found[index] do
			for _, id in ipairs(children[assert(found[index])] or {}) do found[#found + 1] = id end
			index += 1
		end
		self.known = found
	end
	for _, id in ipairs(self.known) do ffi.C.lde_watch_kill(id, isForced and KILL or TERMINATE) end
end

return Tree

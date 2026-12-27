--- How a worker asks the process that has started it. It writes a line, and waits until the answer is there: "-" for
--- nothing, or a line with the length of the answer, and the answer.
const channel = {}

--- A worker prints nothing else to its standard output.
const MARK = "lde asks "

--- For the worker. If nobody is there any more, it ends.
---@param need lde.build.Need
---@return string?
function channel.ask(need)
	io.stdout:write(MARK, need, "\n")
	io.stdout:flush()
	const header = io.stdin:read("*l") --[[@as string?]]
	const size = header and tonumber(header)
	if header and not size then return nil end
	const text = size == 0 and "" or size and io.stdin:read(size) --[[@as string?]]
	if not text then os.exit(1) end ---@cast text -nil
	return text
end

---@param child process.Child
---@param value string?
function channel.reply(child, value)
	child:write(value and #value .. "\n" .. value or "-\n")
end

--- For the other side: what the worker waits for.
---@param child process.Child
---@return lde.build.Need?
function channel.receive(child)
	-- It writes a line at once, and nothing after it before it has an answer.
	return child:take():match(MARK .. "([^\r\n]+)\r?\n")
end

return channel

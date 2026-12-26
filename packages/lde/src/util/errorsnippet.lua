--- Shows an error of a program or a test, with the lines it is about.
const ansi = require("ansi")
const path = require("path")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const highlight = require("lde-core.base.highlight")
const locate = require("lde.util.error-location")
const moduleHint = require("lde.util.module-hint")

const errorsnippet = {}

--- Lines to show before and after the one with the error.
const CONTEXT = 2

--- For `error("")`.
const NO_MESSAGE = "The program failed and gave no reason"

const ASSERTIONS = {
	"greaterEqual", "lessEqual", "notEqual", "deepEqual", "includes", "truthy", "falsy", "greater", "less", "match", "equal",
}

---@param line string
local function expandTabs(line)
	return (line:gsub("\t", "    "))
end

--- What to mark in a line: the assertion that failed, or the variable which the message names.
---@param line string
---@param message string
---@return integer column
---@return integer length
local function findCulprit(line, message)
	if message:find("<eof>", 1, true) then return #line + 1, 1 end
	for _, name in ipairs(ASSERTIONS) do
		const column = line:find("%f[%w_]" .. name .. "%s*%(")
		if column then return column, #name end
	end
	const variable = message:match("^.*'([^']+)'")
	const column = variable and line:find("%f[%w_]" .. variable:gsub("%p", "%%%0") .. "%f[^%w_]")
	if variable and column then return column, #variable end
	return line:find("%S") or 1, 1
end

---@param location lde.ErrorLocation
---@param indent string
---@param stream file*
---@return integer? column
local function printSnippet(location, indent, stream)
	const lines = location.lines
	const failing = lines and lines[location.line]
	if not lines or not failing then return location.column end

	local column, length = location.column, 1
	if not column then column, length = findCulprit(expandTabs(failing), location.message) end ---@cast column -nil
	const last = math.min(#lines, location.line + CONTEXT)
	const width = #tostring(last)
	for number = math.max(1, location.line - CONTEXT), last do
		stream:write(indent, ansi.colorize("gray", ("%" .. width .. "d │ "):format(number)), highlight(expandTabs(assert(lines[number]))), "\n")
		if number == location.line then
			stream:write(indent, ansi.colorize("gray", (" "):rep(width) .. " │ "), (" "):rep(column - 1),
				ansi.colorize("red", ("^"):rep(length)), "\n")
		end
	end
	return column
end

--- Prints why a test failed, and where. Returns false, and prints nothing, if the error has no position.
---@param packageDir string
---@param err string
---@param file string? # That ran, for when the one in the error is not found.
---@return boolean
function errorsnippet.printError(packageDir, err, file)
	const location = locate(err, { dir = packageDir, file = file })
	if not location then return false end
	const prefix = packageDir .. path.separator
	const shown = location.file:sub(1, #prefix) == prefix and location.file:sub(#prefix + 1) or location.file
	print("    " .. location.message)
	print("    " .. ansi.colorize("gray", shown .. ":" .. location.line))
	printSnippet(location, "    ", io.stdout)
	return true
end

--- Prints why a program failed, and where. Returns false, and prints nothing, if the error has no position.
---@param err string
---@param source lde.ErrorSource
---@return boolean
function errorsnippet.printRunError(err, source)
	const location = locate(err, source)
	if not location then return false end
	-- What the program printed comes before.
	io.stdout:flush()
	const column = printSnippet(location, "", io.stderr)
	console.error(location.message ~= "" and location.message or NO_MESSAGE)
	io.stderr:write("  at ", console.path(location.file), ":", location.line, column and ":" .. column or "", "\n")
	const hint = moduleHint(location.message, source.dir)
	if hint then console.hint(hint) end
	return true
end

--- Ends lde because a program failed.
---@param err unknown
---@param source lde.ErrorSource
function errorsnippet.raise(err, source)
	-- `error()` without anything is how some end, like busted: they have said it all.
	if err == nil then os.exit(1) end
	const message = tostring(err)
	if errorsnippet.printRunError(message, source) then os.exit(1) end
	errors.raise(message ~= "" and message or NO_MESSAGE)
end

return errorsnippet

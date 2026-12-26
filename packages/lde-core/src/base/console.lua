--- Everything lde tells its user goes through here, so that it looks the same everywhere.
---
--- Results go to stdout, and so does what a command was asked for. Warnings, errors and progress go to
--- stderr: stdout may be piped or evaluated. Only the mark or the label has a color, the text has none.
--- Messages are plain text, not templates.
---
--- Libraries print nothing. They return what went wrong, and hand warnings to a function they are given.
const ansi = require("ansi")
const env = require("env")
const isTerminal = require("ansi.console").isTerminal

const progress = require("lde-core.base.progress")
const verbosity = require("lde-core.base.verbosity")

const console = {}

---@param mark string
---@param color ansi.Style
---@param message string
---@param detail string?
local function result(mark, color, message, detail)
	if verbosity.isQuiet then return end
	progress.clear()
	io.stdout:write(ansi.colorize(color, mark), " ", message, detail and "  " .. ansi.colorize("gray", detail) or "", "\n")
end

--- Something is done: `✓ Bundled demo.lua  12.3 KB`.
---@param message string
---@param detail string? # Less important: a size, a time, a place.
function console.success(message, detail)
	result("✓", "green", message, detail)
end

--- Something lde did on the way to what it was asked for: it installed what `lde run` needs, say. It is
--- not part of the output.
---@param message string
---@param detail string?
function console.status(message, detail)
	if verbosity.isQuiet then return end
	progress.clear()
	io.stderr:write(ansi.colorize("green", "✓"), " ", message, detail and "  " .. ansi.colorize("gray", detail) or "", "\n")
end

--- One thing that was added, as one line of several.
---@param message string
---@param detail string?
function console.added(message, detail)
	result("+", "green", message, detail)
end

---@param message string
---@param detail string?
function console.removed(message, detail)
	result("-", "red", message, detail)
end

---@param message string
---@param detail string?
function console.changed(message, detail)
	result("~", "yellow", message, detail)
end

--- What lde is doing now, or that there is nothing to do.
---@param message string
---@param detail string?
function console.info(message, detail)
	result("•", "cyan", message, detail)
end

---@param label string
---@param color ansi.Style
---@param message string
local function diagnostic(label, color, message)
	progress.clear()
	io.stderr:write(ansi.colorize(color, label), ansi.colorize("gray", ": "), message, "\n")
end

--- Something is wrong, but lde goes on.
---@param message string
function console.warning(message)
	diagnostic("warning", "yellow", message)
end

--- Something went wrong. To end the command as well, use `errors.raise`.
---@param message string
function console.error(message)
	diagnostic("error", "red", message)
end

--- What the user can do about a warning or an error above.
---@param message string
function console.hint(message)
	diagnostic("hint", "cyan", message)
end

--- Rows with columns below each other. The cells may have styles.
---@param rows string[][]
---@param indent string?
function console.table(rows, indent)
	const widths = {} ---@type integer[]
	for _, row in ipairs(rows) do
		for column, cell in ipairs(row) do widths[column] = math.max(widths[column] or 0, ansi.width(cell)) end
	end
	for _, row in ipairs(rows) do
		const cells = {} ---@type string[]
		for column, cell in ipairs(row) do
			cells[column] = column < #row and ansi.pad(cell, assert(widths[column])) or cell
		end
		io.stdout:write(indent or "", (table.concat(cells, "  "):gsub("%s+$", "")), "\n")
	end
end

--- "1 package", "3 packages"
---@param count integer
---@param noun string
---@return string
function console.count(count, noun)
	return ("%d %s%s"):format(count, noun, count == 1 and "" or "s")
end

--- Empties the terminal. Does nothing if the output goes elsewhere.
function console.clearScreen()
	if isTerminal(1) then io.stdout:write("\27[2J\27[3J\27[H") end
end

--- A path the way one would type it here.
---@param path string
---@return string
function console.path(path)
	const here = env.cwd()
	if here and path == here then return "." end
	if here and path:sub(1, #here + 1):gsub("\\", "/") == here:gsub("\\", "/") .. "/" then return path:sub(#here + 2) end
	const home = env.var("HOME") or env.var("USERPROFILE")
	if home and home ~= "" and path:sub(1, #home + 1) == home .. "/" then return "~" .. path:sub(#home + 1) end
	return path
end

return console

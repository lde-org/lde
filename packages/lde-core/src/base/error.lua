--- Errors which the user can do something about are raised with `raise`, and end lde with a message. Anything else
--- is a bug, and ends it with a traceback. Prefer to return `nil, message` where the caller is not far away.

---@class lde.Error
---@field message string
---@field kind string? # "usage", "network", "build", ...
---@field code integer? # Exit code, by default 1.
---@field hint string? # What the user can do about it.
const Error = {}
Error.__index = Error

---@param self lde.Error
---@return string
function Error.__tostring(self) return self.message end

const errors = {}

---@alias lde.Error.Options { kind?: string, code?: integer, hint?: string }

---@param message string
---@param options lde.Error.Options?
---@return lde.Error
function errors.new(message, options)
	return setmetatable({
		message = message, kind = options?.kind, code = options?.code, hint = options?.hint,
	}, Error)
end

---@param err unknown
---@return err is lde.Error
function errors.isKnown(err)
	return type(err) == "table" and getmetatable(err) == Error
end

---@param message string | lde.Error | nil # An error is raised again as it is.
---@param options lde.Error.Options?
---@return never
function errors.raise(message, options)
	if errors.isKnown(message) then error(message, 0) end
	error(errors.new(tostring(message or "Unknown error"), options), 0)
end

---@param err unknown
---@return string
function errors.message(err)
	return errors.isKnown(err) and err.message or tostring(err)
end

--- lua-sys puts the position in its own loader before a message. It is removed if the real one follows.
---@param message string
---@return string
local function stripLoaderFrame(message)
	const rest = message:match('^%[string "[^"]*"%]:%d+: (.+)$')
	if rest and (rest:find("^%[") or rest:find("^%S+:%d+: ")) then return rest end
	return message
end

--- Shows an error and ends lde.
---@param err unknown
---@param trace string?
function errors.show(err, trace)
	const ansi = require("ansi")
	const console = require("lde-core.base.console")

	if errors.isKnown(err) then
		console.error(stripLoaderFrame(errors.message(err)))
		if err.hint then console.hint(err.hint) end
		os.exit(err.code or 1)
	end

	console.error("lde crashed. This is a bug in lde " .. require("lde-core.base.version"))
	console.hint("Please report it, with the lines below: https://github.com/lde-org/lde/issues/new")
	io.stderr:write("\n", ansi.colorize("gray", trace or tostring(err)), "\n")
	os.exit(2)
end

return errors

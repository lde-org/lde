--- Finds the functions with an `---@export` for `lde compile --shared`, and makes each of them register itself after
--- its `end`. That is on the same line, so errors keep their line numbers.
const annotation = require("lde-core.compile.exports.annotation")
const tokens = require("lde-core.compile.exports.tokens")

const exports = {}

const OPENERS = { ["function"] = true, ["if"] = true, ["do"] = true, ["repeat"] = true } ---@type table<string, true>
const CLOSERS = { ["end"] = true, ["until"] = true } ---@type table<string, true>

--- Puts the annotations of a Teal file into the Lua which was made of it. Teal removes comments, but leaves their
--- lines empty.
---@param lua string
---@param teal string
---@param file string # For errors.
---@return string? source
---@return string? err
function exports.transplant(lua, teal, file)
	if not teal:find("---@export", 1, true) then return lua end
	const lines = {} ---@type string[]
	for line in (lua .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = line end

	local token = tokens.next(teal, 1)
	while token do
		if token.kind == "comment" and annotation.isOne(token.text) then
			const number = tokens.lineOf(teal, token.from)
			if (lines[number] or "x"):find("%S") then
				return nil, file .. ":" .. number .. ": tl generated code on this line, so the ---@export cannot be placed; "
					.. "put it on its own line directly above the `local function`"
			end
			lines[number] = token.text:gsub("%s+$", "")
		end
		token = tokens.next(teal, token.to + 1)
	end
	return table.concat(lines, "\n")
end

--- The end of a function: where its block is closed.
---@param source string
---@param at integer # After its parameters.
---@return integer? to
local function findEnd(source, at)
	local depth, token = 1, tokens.next(source, at)
	while token do
		if token.kind == "word" and OPENERS[token.text] then depth += 1 end
		if token.kind == "word" and CLOSERS[token.text] then depth -= 1 end
		if depth == 0 then return token.to end
		token = tokens.next(source, token.to + 1)
	end
	return nil
end

---@param source string
---@param file string # For errors.
---@return string? source
---@return sea.Export[] | string # What was found, or what is wrong.
function exports.process(source, file)
	const found, insertions = {}, {} ---@type sea.Export[], { at: integer, text: string }[]
	if not source:find("---@export", 1, true) then return source, found end

	---@param at integer
	---@param message string
	---@return nil
	---@return string
	local function fail(at, message) return nil, file .. ":" .. tokens.lineOf(source, at) .. ": " .. message end

	local token = tokens.next(source, 1)
	while token do
		local at = token.to + 1
		if token.kind == "comment" and annotation.isOne(token.text) then
			const export, err = annotation.parse(token.text)
			if not export or err then return fail(token.from, err or "") end
			-- Other comments may be in between.
			local following = tokens.next(source, at)
			while following and following.kind == "comment" and not annotation.isOne(following.text) do
				following = tokens.next(source, following.to + 1)
			end
			const name, after = annotation.readFunction(source, following?.from or #source + 1, export)
			if not name then return fail(token.from, tostring(after)) end
			at = tonumber(after) --[[@as integer]] + 1
			const to = findEnd(source, at)
			if not to then return fail(token.from, "could not find the end of exported function '" .. name .. "'") end
			insertions[#insertions + 1] = {
				at = to, text = (' debug.getregistry()["lde.exports"]["%s"] = %s'):format(export.name, name),
			}
			found[#found + 1] = export
		end
		token = tokens.next(source, at)
	end

	const pieces = {} ---@type string[]
	local copied = 0
	-- One function may be inside of another.
	table.sort(insertions, |one, other| -> one.at < other.at)
	for _, insertion in ipairs(insertions) do
		pieces[#pieces + 1] = source:sub(copied + 1, insertion.at) .. insertion.text
		copied = insertion.at
	end
	return table.concat(pieces) .. source:sub(copied + 1), found
end

return exports

-- Renders Lua errors test-failure style; shared by `lde test`/`run`/`x`.
const ansi = require("ansi")
const fs = require("fs")
local path = require("path")
const console = require("lde-core.base.console")
const highlight = require("lde-core.base.highlight")

const errorsnippet = {}

const CONTEXT = 2

-- Split source text into lines (dropping the empty entry left by a final newline).
---@param src string
---@return string[]
local function splitLines(src)
	local lines = {}
	local pos = 1
	while true do
		const nl = src:find("\n", pos, true)
		if nl then
			lines[#lines + 1] = src:sub(pos, nl - 1)
			pos = nl + 1
		else
			lines[#lines + 1] = src:sub(pos)
			break
		end
	end
	if #lines > 1 and lines[#lines] == "" then lines[#lines] = nil end
	return lines
end

---@param line string
local function expandTabs(line)
	return (line:gsub("\t", "    "))
end

-- Assertion names, longest first so e.g. "greaterEqual" wins over "equal".
const ASSERT_NAMES = {
	"greaterEqual",
	"lessEqual",
	"notEqual",
	"deepEqual",
	"includes",
	"truthy",
	"falsy",
	"greater",
	"less",
	"match",
	"equal"
}

--- Finds the failing assertion call, or the variable named in the error message.
---@param line string
---@param msg string?
---@return number col, number len
local function findCaretCol(line, msg)
	---@param word string
	local function findWord(word)
		local i = 1
		while i <= #line do
			local s = line:find(word, i, true)
			if not s then return nil end
			local e = s + #word
			local before = s > 1 and line:sub(s - 1, s - 1) or ""
			const after = line:sub(e, e)
			if not before:match("[%w_]") and not after:match("[%w_]") then
				return s
			end
			i = e
		end
	end

	for _, name in ipairs(ASSERT_NAMES) do
		local i = 1
		while i <= #line do
			local s = line:find(name, i, true)
			if not s then break end
			local e = s + #name
			local before = s > 1 and line:sub(s - 1, s - 1) or ""
			if not before:match("[%w_]") then
				local j = e
				while j <= #line and line:sub(j, j):match("%s") do j = j + 1 end
				if line:sub(j, j) == "(" then
					return s, #name
				end
			end
			i = e
		end
	end

	-- The quoted variable named by a runtime error, e.g. (local 'x').
	if msg then
		const var = msg:match("^.*'([^']+)'")
		if var then
			local s = findWord(var)
			if s then return s, #var end
		end
	end

	local first = line:find("%S")
	return first or 1, 1
end

---@param packageDir string
---@param msg string
local function makeRelative(packageDir, msg)
	-- Escape pattern magic characters so a path with "-", ".", etc. matches literally.
	local prefix = packageDir .. path.separator
	prefix = prefix:gsub("([^%w])", "%%%1")
	return (string.gsub(msg, prefix, ""))
end

--- True when `s` starts with `<file>:<line>: `; a path with spaces only counts when it carries a separator, so a loader frame isn't mistaken for one.
---@param s string
local function isLocationStart(s)
	if s:match("^%S+:%d+: ") then return true end
	return s:match("^%S*[/\\].-:%d+: ") ~= nil
end

--- Strip the lua-sys loader/searcher frames that prefix the real position, so the renderer finds the file on disk; an eval-chunk frame *is* the position, so it is left alone.
---@param msg string
local function stripNestedFrames(msg)
	-- Chunk-loader frames nest innermost-last.
	while true do
		local rest = msg:match("^%[string \"[^\"]*\"%]:%d+: (.+)$")
		if not rest or not isLocationStart(rest) then break end
		msg = rest
	end

	-- Module searcher wrapper: the real position is on the following line.
	return (msg:gsub("^error loading module .-\n%s*", "", 1))
end

---@param err string
---@return string? file # chunk name (brackets stripped for file paths)
---@return integer? line
---@return integer? col # compiler-reported column, when available
---@return string msg
local function parseError(err)
	if type(err) ~= "string" then
		-- Non-string errors (an lde.Error table, a raw table, ...) would make the :match calls below raise; tostring gives the message.
		err = tostring(err)
	end
	-- Compile errors: strip the "Failed to compile <path>:" wrapper and prefer the compiler's "path:line:col: msg" position.
	const compileFile, compileErr = err:match("^Failed to compile (.-):\n(.*)$")
	if compileFile then
		local file, line, col, msg = compileErr:match("^(.-):(%d+):(%d+): (.*)$")
		if file then
			return path.normalize(file), tonumber(line), tonumber(col), msg
		end

		-- Unrecognized compiler format: parse the unwrapped text below.
		err = compileErr
	end

	-- Strip loader/searcher frames so the file below resolves on disk.
	err = stripNestedFrames(err)

	-- The message may have more lines, with positions of its own: what a program printed, say.
	const first, rest = err:match("^([^\n]*)(.*)$")
	local file, line, msg = (first or ""):match("^(.*):(%d+): (.*)$")
	if file then msg ..= rest else file, line, msg = err:match("^(.*):(%d+): (.*)$") end
	if not file then return nil, nil, nil, err end

	-- The last bracketed chunk name is the innermost source; real files are chunk-named by path, eval chunks ("-e", "...") keep their brackets.
	local inner = file:match(".*%[string \"(.-)\"%]$") or file:match(".*%[(.-)%]$")

	if inner and inner:match("[/\\]") then
		return inner, tonumber(line), nil, msg
	end

	return file, tonumber(line), nil, msg
end

--- Candidate paths for a failure's source, in lookup order (the first resolves LuaJIT's truncated short_src tail under pkgDir).
---@param pkgDir string
---@param msgFile string
---@param knownFile? string
---@return string[]
local function sourceCandidates(pkgDir, msgFile, knownFile)
	const candidates = {}
	msgFile = msgFile:gsub("^@", "")

	if msgFile:match("^%.%.%.") then
		-- Truncated short_src: find the real file by its path tail.
		local rest = msgFile:gsub("^%.%.%.[/\\]*", "")
		while rest ~= "" do
			const candidate = path.join(pkgDir, rest)
			if fs.exists(candidate) then
				candidates[#candidates + 1] = candidate
				break
			end
			rest = rest:match("^[^/\\]*[/\\](.*)$") or ""
		end
	else
		candidates[#candidates + 1] = msgFile
		if not (msgFile:match("^/") or msgFile:match("^%a:[/\\]")) then
			candidates[#candidates + 1] = path.join(pkgDir, msgFile)
		end
	end

	if knownFile then candidates[#candidates + 1] = knownFile end
	return candidates
end

--- Resolve the file to read for a failure: LuaJIT truncates long short_src names to "..." + tail, so that tail is searched under pkgDir (stripping leading fragments, since the cut can land mid-component) before the known file.
---@param pkgDir string
---@param msgFile string
---@param knownFile? string
local function resolveSource(pkgDir, msgFile, knownFile)
	for _, c in ipairs(sourceCandidates(pkgDir, msgFile, knownFile)) do
		if fs.exists(c) then
			local src = fs.read(c)
			if src then
				-- Prefer the source tests/ copy over the built target/tests/ mirror (same file).
				const testsPrefix = path.join(pkgDir, "target", "tests") .. path.separator
				if c:sub(1, #testsPrefix) == testsPrefix then
					const srcTests = path.join(pkgDir, "tests", c:sub(#testsPrefix + 1))
					if fs.exists(srcTests) then c = srcTests end
				end
				return c, src
			end
		end
	end

	return nil, nil
end

--- Like resolveSource but without reading; normalizes a possibly-truncated path before a caller remap matches against it.
---@param pkgDir string
---@param msgFile string
---@param knownFile? string
local function resolveFile(pkgDir, msgFile, knownFile)
	for _, c in ipairs(sourceCandidates(pkgDir, msgFile, knownFile)) do
		if fs.exists(c) then return c end
	end
	return nil
end

---@class lde.errorsnippet.Location
---@field file string
---@field line integer
---@field column integer? # Only compilers know it.
---@field message string
---@field lines string[]? # Of the file, if it was found.

--- Finds the place an error is about.
---@param pkgDir string
---@param err string
---@param knownFile string? # The file that ran, for when the one in the error is not found.
---@param remap (fun(file: string): string?)? # Another path for the file.
---@return lde.errorsnippet.Location? # Nothing if the error has no position.
local function locate(pkgDir, err, knownFile, remap)
	local file, line, column, message = parseError(err)
	if not file or not line then return nil end

	-- First, as LuaJIT shortens long names, and `remap` needs the whole one.
	const resolved = resolveFile(pkgDir, file, knownFile)
	const mapped = remap and remap(resolved or file)
	if resolved or mapped then
		knownFile = knownFile or file
		file = mapped or resolved or file
	end

	const actual, source = resolveSource(pkgDir, file, knownFile)
	const lines = source and splitLines(source)
	-- An error at '<eof>' is one line after the last.
	const shown = lines and line == #lines + 1 and #lines > 0 and #lines or line
	if not actual or not lines or shown > #lines then
		return { file = file, line = line, column = column, message = message }
	end
	return { file = actual, line = shown, column = column, message = message, lines = lines }
end

--- Prints the lines around an error, with marks below its place.
---@param location lde.errorsnippet.Location
---@param indent string
---@return integer? column
local function printSnippet(location, indent)
	const lines = location.lines
	const failing = lines and lines[location.line]
	if not lines or not failing then return location.column end

	const text = expandTabs(failing)
	local column, length = location.column, 1
	if not column then
		if location.message:find("<eof>", 1, true) then
			column = #text + 1
		else
			column, length = findCaretCol(text, location.message)
		end
	end ---@cast column -nil

	const last = math.min(#lines, location.line + CONTEXT)
	const width = #tostring(last)
	for number = math.max(1, location.line - CONTEXT), last do
		print(indent .. ansi.colorize("gray", ("%" .. width .. "d │ "):format(number)) .. highlight(expandTabs(assert(lines[number]))))
		if number == location.line then
			print(indent .. ansi.colorize("gray", (" "):rep(width) .. " │ ") .. (" "):rep(column - 1)
				.. ansi.colorize("red", ("^"):rep(length)))
		end
	end
	return column
end

--- Prints why a test failed, and where. Returns false, and prints nothing, if the error has no position.
---@param pkgDir string
---@param err string
---@param knownFile string? # The file that ran, for when the one in the error is not found.
---@param remap (fun(file: string): string?)? # Another path for the file.
---@return boolean
function errorsnippet.printError(pkgDir, err, knownFile, remap)
	const location = locate(pkgDir, err, knownFile, remap)
	if not location then return false end
	print("    " .. location.message)
	print("    " .. ansi.colorize("gray", makeRelative(pkgDir, location.file) .. ":" .. location.line))
	printSnippet(location, "    ")
	return true
end

--- Prints why a program failed, and where. Returns false, and prints nothing, if the error has no position.
---@param pkgDir string
---@param err string
---@param knownFile string? # The file that ran, for when the one in the error is not found.
---@param remap (fun(file: string): string?)? # Another path for the file.
---@return boolean
function errorsnippet.printRunError(pkgDir, err, knownFile, remap)
	const location = locate(pkgDir, err, knownFile, remap)
	if not location then return false end
	const column = printSnippet(location, "")
	io.stdout:flush()
	console.error(location.message)
	io.stderr:write("  at ", console.path(location.file), ":", location.line, column and ":" .. column or "", "\n")
	const hint = require("lde.util.modulehint")(location.message, pkgDir)
	if hint then console.hint(hint) end
	return true
end

return errorsnippet

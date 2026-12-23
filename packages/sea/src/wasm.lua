--- Reads the symbols of WebAssembly object files. The FFI of a VM in
--- WebAssembly finds a C function through a table made at build time, which
--- needs the exact signature of each function.

const bit = require("bit")

const wasm = {}

const MAGIC = "\0asm"

--- Letters for value types: i32, i64, f32, f64.
---@type table<number, string>
const VALUE_TYPES = { [0x7f] = "i", [0x7e] = "l", [0x7d] = "f", [0x7c] = "d" }

---@param data string
---@return boolean
function wasm.isWasm(data)
	return data:sub(1, 4) == MAGIC
end

--- Defined symbols of an object file and their signatures: "i(ld)" is a
--- function with an i64 and a f64 argument which returns an i32, "v()" one
--- without arguments and result, and "data" is a variable.
---@param data string
---@return table<string, string>
function wasm.symbols(data)
	---@type table<string, string>
	const symbols = {}
	local at = #MAGIC + 5 -- The version is a 32 bit number.

	local function readByte()
		const value = data:byte(at)
		if not value then error("truncated WebAssembly object", 0) end ---@cast value -nil
		at = at + 1
		return value
	end

	local function readNumber()
		local value, scale = 0, 1
		while true do
			const byte = readByte()
			value = value + byte % 128 * scale
			if byte < 128 then return value end
			scale = scale * 128
		end
	end

	local function readName()
		const length = readNumber()
		at = at + length
		return data:sub(at - length, at - 1)
	end

	local function skipLimits()
		const flags = readNumber()
		readNumber()
		if flags % 2 == 1 then readNumber() end
	end

	---@return string arguments
	---@return integer count
	local function readTypes()
		const count = readNumber()
		local letters = ""
		for _ = 1, count do letters = letters .. (VALUE_TYPES[readByte()] or "?") end
		return letters, count
	end

	---@type table<number, string>, table<number, string?>
	local types, functions = {}, {}
	local imported = 0

	local function readImports()
		for _ = 1, readNumber() do
			readName()
			readName()
			const kind = readByte()
			if kind == 0 then
				functions[imported] = types[readNumber()]
				imported = imported + 1
			elseif kind == 1 then
				readByte()
				skipLimits()
			elseif kind == 2 then
				skipLimits()
			elseif kind == 3 then
				at = at + 2
			else
				at = at + 1
				readNumber()
			end
		end
	end

	-- Flags of a symbol, see "Linking.md" of the WebAssembly tool conventions.
	const LOCAL, HIDDEN, UNDEFINED, EXPLICIT_NAME = 2, 4, 16, 64

	local function readSymbols()
		for _ = 1, readNumber() do
			const kind = readByte()
			const flags = readNumber()
			const isDefined = bit.band(flags, UNDEFINED) == 0
			const isVisible = isDefined and bit.band(flags, LOCAL + HIDDEN) == 0
			if kind == 1 then
				const name = readName()
				if isDefined then
					readNumber()
					readNumber()
					readNumber()
				end
				if isVisible then symbols[name] = "data" end
			elseif kind == 3 then
				readNumber()
			else
				const index = readNumber()
				if isDefined or bit.band(flags, EXPLICIT_NAME) ~= 0 then
					const name = readName()
					const signature = functions[index]
					if kind == 0 and isVisible and signature then symbols[name] = signature end
				end
			end
		end
	end

	while at <= #data do
		const id = readByte()
		const size = readNumber()
		const stop = at + size
		if id == 1 then
			for index = 0, readNumber() - 1 do
				readByte()
				const arguments = readTypes()
				const results, count = readTypes()
				types[index] = (count == 0 and "v" or count == 1 and results or "?") .. "(" .. arguments .. ")"
			end
		elseif id == 2 then
			readImports()
		elseif id == 3 then
			for index = 0, readNumber() - 1 do functions[imported + index] = types[readNumber()] end
		elseif id == 0 and readName() == "linking" then
			readNumber()
			while at < stop do
				const subsection = readByte()
				const subsectionStop = readNumber() + at
				if subsection == 8 then readSymbols() end
				at = subsectionStop
			end
		end
		at = stop
	end

	return symbols
end

return wasm

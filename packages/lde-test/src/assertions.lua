--- The assertions of `lde-test`. Their types are in init.lua.
---
--- It runs in the Lua state of the tests, to which it is handed as bytecode: it may only use globals and what is
--- inside the function.
return function()
	const assertions = {}

	--- Blames the line of the test which called the assertion.
	---@param message string
	---@param context string? # What the test says about it.
	local function fail(message, context)
		if context and context ~= "" then message ..= " (" .. context .. ")" end
		error(message, 3)
	end

	---@param message string
	---@param actual unknown
	---@param expected unknown
	local function compared(message, actual, expected)
		return "Expected " .. tostring(actual) .. " " .. message .. " " .. tostring(expected)
	end

	---@param actual unknown
	---@param expected unknown
	---@param context string?
	function assertions.equal(actual, expected, context)
		if actual ~= expected then fail(compared("to equal", actual, expected), context) end
	end

	---@param actual unknown
	---@param unexpected unknown
	---@param context string?
	function assertions.notEqual(actual, unexpected, context)
		if actual == unexpected then fail(compared("not to equal", actual, unexpected), context) end
	end

	---@param value unknown
	---@param context string?
	function assertions.truthy(value, context)
		if not value then fail("Expected value to be truthy, got " .. tostring(value), context) end
	end

	---@param value unknown
	---@param context string?
	function assertions.falsy(value, context)
		if value then fail("Expected value to be falsy, got " .. tostring(value), context) end
	end

	---@param text string
	---@param part string
	---@param context string?
	function assertions.includes(text, part, context)
		if not text:find(part, 1, true) then fail("Expected string to include '" .. part .. "'", context) end
	end

	---@param actual number
	---@param limit number
	---@param context string?
	function assertions.greater(actual, limit, context)
		if not (actual > limit) then fail(compared("to be greater than", actual, limit), context) end
	end

	---@param actual number
	---@param limit number
	---@param context string?
	function assertions.less(actual, limit, context)
		if not (actual < limit) then fail(compared("to be less than", actual, limit), context) end
	end

	---@param actual number
	---@param limit number
	---@param context string?
	function assertions.greaterEqual(actual, limit, context)
		if not (actual >= limit) then fail(compared("to be greater than or equal to", actual, limit), context) end
	end

	---@param actual number
	---@param limit number
	---@param context string?
	function assertions.lessEqual(actual, limit, context)
		if not (actual <= limit) then fail(compared("to be less than or equal to", actual, limit), context) end
	end

	---@param entries table<unknown, unknown>
	function assertions.count(entries)
		local count = 0
		for _ in pairs(entries) do count += 1 end
		return count
	end

	--- The first difference between two values, if there is one.
	---@param actual unknown
	---@param expected unknown
	---@param place string # Where in the values this is.
	---@return string?
	local function findDifference(actual, expected, place)
		if actual == expected then return nil end
		if type(actual) ~= type(expected) then
			return "Expected " .. place .. " to be " .. type(expected) .. ", got " .. type(actual)
		end
		if type(actual) ~= "table" or type(expected) ~= "table" then
			return "Expected " .. place .. " to equal " .. tostring(expected) .. ", got " .. tostring(actual)
		end
		if getmetatable(actual) ~= getmetatable(expected) then return "Expected " .. place .. " metatables to match" end
		for key, value in pairs(expected) do
			const difference = findDifference(actual[key], value, place .. "." .. tostring(key))
			if difference then return difference end
		end
		for key in pairs(actual) do
			if expected[key] == nil then return "Unexpected key " .. place .. "." .. tostring(key) end
		end
		return nil
	end

	---@param actual unknown
	---@param expected unknown
	---@param context string?
	function assertions.deepEqual(actual, expected, context)
		const difference = findDifference(actual, expected, "<root>")
		if difference then fail(difference, context) end
	end

	--- Like `findDifference`, but there may be more keys than expected.
	---@param actual table<unknown, unknown>
	---@param expected table<unknown, unknown>
	---@param place string
	---@return string?
	local function findMismatch(actual, expected, place)
		for key, value in pairs(expected) do
			const found, inner = actual[key], place .. "." .. tostring(key)
			if type(value) == "table" and type(found) == "table" then
				const mismatch = findMismatch(found, value, inner)
				if mismatch then return mismatch end
			elseif found ~= value then
				return "Expected " .. inner .. " to equal " .. tostring(value) .. ", got " .. tostring(found)
			end
		end
		return nil
	end

	---@param actual table<unknown, unknown>
	---@param expected table<unknown, unknown>
	---@param context string?
	function assertions.match(actual, expected, context)
		if type(actual) ~= "table" then fail("Expected a table, got " .. type(actual), context) end
		const mismatch = findMismatch(actual, expected, "<root>")
		if mismatch then fail(mismatch, context) end
	end

	---@param run fun()
	---@param expected unknown # A message is compared without the position which Lua puts before it.
	---@param context string?
	function assertions.errors(run, expected, context)
		local isDone, err = pcall(run)
		if isDone then fail("Expected function to throw an error, but it did not", context) end
		if expected == nil then return end
		if type(err) == "string" and type(expected) == "string" then err = err:gsub("^.-:%d+: ", "", 1) end
		if err ~= expected then
			fail("Expected error to equal " .. tostring(expected) .. ", got " .. tostring(err), context)
		end
	end

	return assertions
end

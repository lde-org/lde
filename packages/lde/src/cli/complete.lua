--- `lde __complete <words...>`, which the scripts of `lde completion` ask: prints what the last word may be, one
--- per line. Nothing means that the shell shall offer files.
const candidates = require("lde.cli.candidates")
const list = require("lde.cli.list")
const options = require("lde.cli.options")

---@param words string[]
---@param current string
---@return boolean hasAny
local function offer(words, current)
	const seen, matching = {}, {} ---@type table<string, true>, string[]
	for _, word in ipairs(words) do
		if word:sub(1, #current) == current and not seen[word] then
			seen[word] = true
			matching[#matching + 1] = word
		end
	end
	table.sort(matching)
	for _, word in ipairs(matching) do print(word) end
	return #matching > 0
end

---@param available lde.CommandOption[][]
---@param name string?
---@return lde.CommandOption?
local function findOption(available, name)
	for _, group in ipairs(available) do
		for _, option in ipairs(group) do
			if option.name == name or option.short == name then return option end
		end
	end
	return nil
end

--- The word which names the command, if it is there already.
---@param words string[]
---@return string?
local function findCommand(words)
	const available = { options.everywhere, options.withoutCommand }
	local index = 1
	while index < #words do
		const word = assert(words[index])
		if word:sub(1, 1) ~= "-" then return word end
		index += findOption(available, word)?.value and 2 or 1
	end
	return nil
end

---@param words string[] # What follows `lde`. The last one is being typed, and may be empty.
local function complete(words)
	const current = words[#words] or ""
	for index = 1, #words - 1 do
		if words[index] == "--" then return end
	end
	if current == "--" or current:find("^%-.*=") then return end

	const name = findCommand(words)
	const command = name and list.find(name) or nil
	local own = options.withoutCommand
	if name then own = command and command.options or {} end
	const available = { options.everywhere, own } ---@type lde.CommandOption[][]
	const previous = #words > 1 and findOption(available, words[#words - 1]) or nil
	if previous?.value then
		offer(previous.choices or {}, current)
	elseif current:sub(1, 1) == "-" then
		const names = {} ---@type string[]
		for _, group in ipairs(available) do
			for _, option in ipairs(group) do
				names[#names + 1] = option.name
				if option.short then names[#names + 1] = option.short end
			end
		end
		offer(names, current)
	elseif command then
		if command.complete then offer(command.complete(current), current) end
	elseif not name then
		const names = list.names(true)
		for _, script in ipairs(candidates.scripts()) do names[#names + 1] = script end
		offer(names, current)
	end
end

return complete

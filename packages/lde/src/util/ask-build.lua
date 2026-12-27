--- Asks whether a build may do something, in one line. Only what is unusual gets a second one.
const ansi = require("ansi")
const tui = require("tui")

const progress = require("lde-core.base.progress")
const terminal = require("lde.util.prompt").terminal

const NO_LIMITS = "This system has no sandbox, so it could do whatever you can."

---@class lde.BuildChoice
---@field label string # The first letter chooses it.
---@field answer lde.build.Answer

---@param choices lde.BuildChoice[]
---@param selected integer
---@return string
local function drawChoices(choices, selected)
	const parts = {} ---@type string[]
	for index, choice in ipairs(choices) do
		parts[index] = index == selected and ansi.colorize("cyan", (terminal:isUnicode() and "❯ " or "> ") .. choice.label)
			or "  " .. ansi.colorize("gray", choice.label)
	end
	return table.concat(parts, " ")
end

--- Goes on until something is chosen.
---@param choices lde.BuildChoice[]
---@param draw fun(selected: integer)
---@return lde.BuildChoice? # nil if cancelled.
local function choose(choices, draw)
	local selected = 1
	while true do
		draw(selected)
		const key = terminal:readKey()
		if not key or key == "escape" or key == "ctrl+c" or key == "ctrl+d" then return nil end
		if key == "enter" then return choices[selected] end
		if key == "right" or key == "down" or key == "tab" then selected = selected % #choices + 1 end
		if key == "left" or key == "up" then selected = (selected - 2) % #choices + 1 end
		for _, choice in ipairs(choices) do
			if choice.label:sub(1, 1) == key:lower() then return choice end
		end
	end
end

---@param question lde.build.Question
---@return lde.build.Answer
local function ask(question)
	const from = question.origin
	const id = from.id or ""
	const isRock = id:find("^rocks:") ~= nil
	const isKnown = isRock or id:find("^registry:") ~= nil
	progress.clear()

	const choices = { { label = "yes", answer = "once" } } ---@type lde.BuildChoice[]
	-- Of what has no owner, only this very commit or archive is remembered.
	if from.id then choices[2] = { label = isKnown and "always" or "always for this version", answer = "always" } end
	choices[#choices + 1] = { label = "no", answer = "decline" }

	const text = "Allow " .. ansi.colorize("bold", (isRock and "rocks:" or "") .. from.name) .. " to " .. question.description .. "?"
	if not isKnown then terminal:write(ansi.colorize("gray", from.name .. " is from " .. from.place) .. "\n") end
	if not question.isIsolated then terminal:write(ansi.colorize("yellow", NO_LIMITS) .. "\n") end

	const live = tui.Live.new(terminal, true)
	const chosen = terminal:withKeys(|| -> choose(choices, function(selected)
		const line, answers = ansi.colorize("cyan", "? ") .. text, drawChoices(choices, selected)
		-- The answers must not be cut off.
		const fits = ansi.width(line .. " " .. answers) < terminal:columns()
		live:draw(fits and { line .. " " .. answers } or { line, answers })
	end))
	live:clear()
	const isAllowed = chosen ~= nil and chosen.answer ~= "decline"
	const mark = isAllowed and ansi.colorize("green", terminal:isUnicode() and "✓ " or "+ ") or ansi.colorize("red", "x ")
	terminal:write(mark .. text .. " " .. ansi.colorize("gray", chosen and chosen.label or "cancelled") .. "\n")
	if not chosen then os.exit(1) end ---@cast chosen -nil
	return chosen.answer
end

return ask

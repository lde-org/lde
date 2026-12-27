--- Asks whether a build script may do something.
const ansi = require("ansi")

const progress = require("lde-core.base.progress")
const prompt = require("lde.util.prompt")

const LIMITS = "It can only write to its own build directory, and cannot read your files."
const LIMITS_OFFLINE = "It can only write to its own build directory, has no network, and cannot read your files."
const NO_LIMITS = "This system cannot lock it in: it could do whatever you can."

---@param question lde.build.Question
---@return lde.build.Answer
local function ask(question)
	const from = question.origin
	progress.clear()
	const choices = { { value = "once", detail = "ask again the next time" } } ---@type tui.Choice[]
	if from.id then
		const isPublished = from.id:find("^registry:") ~= nil or from.id:find("^rocks:") ~= nil
		choices[2] = { value = "always", detail = isPublished and "for this package, also when it is updated" or "for exactly this version" }
	end
	choices[#choices + 1] = { value = "decline", detail = "do not build it" }
	print(ansi.colorize("bold", from.name) .. " wants to " .. table.concat(question.descriptions, " and to "))
	print(ansi.colorize("gray", "  from " .. from.place))
	print(question.isIsolated and ansi.colorize("gray", "  " .. (question.isOffline and LIMITS_OFFLINE or LIMITS)) or ansi.colorize("yellow", "  " .. NO_LIMITS))
	return prompt.choose("Allow it?", choices) --[[@as lde.build.Answer]]
end

return ask

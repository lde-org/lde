--- Questions to the user. They end lde if the user cancels.
const tui = require("tui")

const terminal = tui.Terminal.new("stdout")

const prompt = { terminal = terminal, isInteractive = terminal:isInteractive() }

---@param question string
---@param default string?
---@param check (fun(answer: string): string?)? # Returns what is wrong with the answer.
---@return string
function prompt.ask(question, default, check)
	const answer = tui.prompt.ask({ terminal = terminal, question = question, default = default, check = check })
	if not answer then os.exit(1) end
	return answer
end

---@param question string
---@param choices tui.Choice[]
---@return string
function prompt.choose(question, choices)
	const choice = tui.prompt.select({ terminal = terminal, question = question, choices = choices })
	if not choice then os.exit(1) end
	return choice
end

return prompt

--- What `lde new` and `lde init` ask for. In a pipe nobody can answer, so there the defaults are used.
const tui = require("tui")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")

const terminal = tui.Terminal.new("stdout")

const prompt = { terminal = terminal, isInteractive = terminal:isInteractive() }

---@param question string
---@param default string?
---@param check (fun(answer: string): string?)? # Returns what is wrong with the answer.
---@return string? answer # Nothing if cancelled.
function prompt.ask(question, default, check)
	return tui.prompt.ask({ terminal = terminal, question = question, default = default, check = check })
end

--- Ends lde if the user cancels.
---@param question string
---@param choices tui.Choice[]
---@return string
local function choose(question, choices)
	const choice = tui.prompt.select({ terminal = terminal, question = question, choices = choices })
	if not choice then os.exit(1) end
	return choice
end

---Pre-install the scaffolded language's compiler so the first run doesn't download it; failures only warn.
---@param language "lua"|"teal"
function prompt.ensureCompiler(language)
	if language == "teal" then
		local ok, err = pcall(function() require("lde-core.language.teal"):ensure() end)
		if not ok then
			console.warning("Failed to install the Teal compiler: " .. errors.message(err))
		end
	end
end

--- One of a few values, from a flag.
---@param args clap.Args
---@param flag string
---@param first string
---@param second string
---@return string?
local function takeOption(args, flag, first, second)
	const value = args:option(flag)
	if value and value ~= first and value ~= second then
		errors.raise(("Invalid --%s '%s' (expected '%s' or '%s')"):format(flag, value, first, second))
	end
	return value
end

--- What the flags say about a new package. To be read before the arguments without a flag.
---@param args clap.Args
---@return lde.Package.InitOptions
function prompt.takeScaffoldOptions(args)
	return {
		type = takeOption(args, "type", "blank", "library") --[[@as "blank"|"library"?]],
		language = takeOption(args, "language", "lua", "teal") --[[@as "lua"|"teal"?]],
		name = args:option("name"),
	}
end

--- Asks for what the flags did not say.
---@param options lde.Package.InitOptions
function prompt.askScaffoldOptions(options)
	if not prompt.isInteractive then return end
	options.type = options.type or choose("Project type", {
		{ value = "blank", detail = "prints hello world" },
		{ value = "library", detail = "other projects can require() it" },
	}) --[[@as "blank"|"library"]]
	options.language = options.language or choose("Language", {
		{ value = "lua" },
		{ value = "teal", detail = "Lua with types" },
	}) --[[@as "lua"|"teal"]]
end

return prompt

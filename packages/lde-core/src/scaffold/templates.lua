--- The files of a new project.
const util = require("util")

const dedent = util.dedent

const templates = {}

--- By kind and language.
templates.entries = { ---@type table<string, table<string, string>>
	blank = {
		lua = "print('Hello, world!')",
		teal = dedent([[
			local name: string = "world"
			print("Hello, " .. name .. "!")
		]]),
	},
	library = {
		lua = dedent([[
			local M = {}

			---Greets a name with a friendly message.
			---@param name string
			---@return string
			function M.greet(name)
				return "Hello, " .. name .. "!"
			end

			return M
		]]),
		teal = dedent([[
			local M = {}

			---Greets a name with a friendly message.
			function M.greet(name: string): string
				return "Hello, " .. name .. "!"
			end

			return M
		]]),
	},
}

templates.tealConfig = dedent([[
	return {
		include_dir = { "target" },
	}
]])

--- For lye, the type checker.
templates.lye = dedent([[
	{
		"$schema": "https://raw.githubusercontent.com/lye-org/lye/master/schemas/lye.schema.json"
	}
]])

templates.luaLanguageServer = dedent([[
	{
		"$schema": "https://raw.githubusercontent.com/sumneko/vscode-lua/master/setting/schema.json",
		"diagnostics": {
			"disable": [
				"duplicate-doc-field",
				"duplicate-index",
				"duplicate-set-field",
				"duplicate-doc-alias"
			]
		},
		"runtime": {
			"version": "LuaJIT",
			"path": ["./target/?.lua", "./target/?/init.lua"]
		},
		"workspace": {
			"library": ["target"]
		}
	}
]])

templates.agents = dedent([[
	# Using lde

	This project is built using lde. Read https://lde.sh/llms.txt for everything you need
	to know about building, running, handling dependencies and running tests.
]])

---@param name string
---@param isTeal boolean
---@return string
function templates.manifest(name, isTeal)
	const lines = { "{", '\t"name": "' .. name .. '",', '\t"version": "0.1.0",' }
	if isTeal then
		lines[#lines + 1] = '\t"scripts": {\n\t\t"check": "ldx rocks:tl check -I target src/init.tl"\n\t},'
	end
	lines[#lines + 1] = '\t"dependencies": {}\n}'
	return table.concat(lines, "\n")
end

return templates

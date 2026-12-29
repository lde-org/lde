--- Makes a new project, in a directory which may have files already. None of them is replaced.
const env = require("env")
const fs = require("fs")
const path = require("path")
const util = require("util")

const console = require("lde-core.base.console")
const errors = require("lde-core.base.error")
const packages = require("lde-core.package")
const templates = require("lde-core.scaffold.templates")

const git2 = util.lazy(|| -> require("git2-sys"))

---@class lde.Package.InitOptions
---@field type string? # "blank" is a program, which is the default, and "library" a module.
---@field language string? # "lua" or "teal"
---@field name string? # By default that of the directory.

--- Programs that read an AGENTS.md. Claude reads a CLAUDE.md.
const AGENTS = { "opencode", "dsh", "pi", "zed", "gemini", "codex", "reasonix" }

---@param name string
---@return boolean
local function hasProgram(name)
	const isWindows = jit.os == "Windows"
	for dir in (env.var("PATH") or ""):gmatch(isWindows and "[^;]+" or "[^:]+") do
		for _, extension in ipairs(isWindows and { ".exe", ".cmd", ".bat" } or { "" }) do
			if fs.isfile(path.join(dir, name .. extension)) then return true end
		end
	end
	return false
end

---@return string? file
local function getAgentFile()
	for _, name in ipairs(AGENTS) do
		if hasProgram(name) then return "AGENTS.md" end
	end
	return hasProgram("claude") and "CLAUDE.md" or nil
end

---@param dir string
---@param name string
---@param content string
local function write(dir, name, content)
	const file = path.join(dir, name)
	if not fs.exists(file) then fs.write(file, content:gsub("\n$", "") .. "\n") end
end

---@param dir string
---@param entry string
local function ignore(dir, entry)
	const file = path.join(dir, ".gitignore")
	const content = fs.read(file) or ""
	if content:find(entry, 1, true) then return end
	fs.write(file, content .. (content ~= "" and content:sub(-1) ~= "\n" and "\n" or "") .. entry .. "\n")
end

--- lye is what understands everything lde has. The other one only gets its file where it is all there is.
---@param dir string
local function configureChecker(dir)
	if not hasProgram("lye") and hasProgram("lua-language-server") then
		write(dir, ".luarc.json", templates.luaLanguageServer)
		return
	end
	write(dir, "lye.json", templates.lye)
	ignore(dir, "/.lye/")
end

---@param dir string
local function createRepository(dir)
	if git2().discover(dir) then return end
	if not git2().init(dir) then console.warning("Failed to create a git repository") end
end

---@param name string
local function checkName(name)
	if name:find("[%s/\\]") then
		errors.raise("Invalid package name: '" .. name .. "' (no spaces or path separators)")
	end
	if name == "tests" then
		errors.raise("The name 'tests' is reserved for the directory with the tests; choose another name")
	end
end

---@param dir string
---@param options lde.Package.InitOptions?
---@return lde.Package
local function scaffold(dir, options)
	const kind, language = options?.type or "blank", options?.language or "lua"
	const entries = templates.entries[kind]
	if not entries then errors.raise("Unknown project type: " .. kind .. " (expected 'blank' or 'library')") end
	const entry = entries[language]
	if not entry then errors.raise("Unknown language: " .. language .. " (expected 'lua' or 'teal')") end
	const name = options?.name ~= "" and options?.name or path.basename(dir)
	checkName(name)
	if fs.exists(path.join(dir, "lde.json")) then errors.raise("Directory already contains lde.json: " .. dir) end

	const isTeal = language == "teal"
	const hasSource = fs.exists(path.join(dir, "src"))
	fs.mkdirAll(path.join(dir, "src"))
	write(dir, "lde.json", templates.manifest(name, isTeal))
	if not hasSource then write(dir, path.join("src", isTeal and "init.tl" or "init.lua"), entry) end
	if isTeal then write(dir, "tlconfig.lua", templates.tealConfig) else configureChecker(dir) end
	const agentFile = getAgentFile()
	if agentFile then write(dir, agentFile, templates.agents(name, isTeal)) end
	ignore(dir, "/target/")
	createRepository(dir)

	const package, err = packages.open(dir)
	if not package then errors.raise(err) end
	return package
end

return scaffold

--- The compiler says itself which headers it has read, as a rule for make.
const fs = require("fs")
const path = require("path")

const arguments = require("lde-build.arguments")

const depfile = {}

--- Whether the compiler can be asked for them: not for plain assembly, and not if the script asks for something like
--- that itself.
---@param args string[]
---@param source string
---@return boolean
function depfile.isPossible(args, source)
	for _, arg in ipairs(args) do
		if arg:find("^%-M") then return false end
	end
	return path.extension(source) ~= "s"
end

---@param file string
---@return string[]
function depfile.flags(file) return { "-MD", "-MF", file } end

---@param usage lde.build.Usage
---@param file string
---@param dir string # In which the compiler ran.
---@return boolean isKnown
function depfile.note(usage, file, dir)
	const text = fs.read(file)
	const list = text and text:gsub("\\\r?\n", " "):match("^.-:%s(.*)$")
	if not list then return false end
	-- A space in a name has a backslash, and a dollar is written twice.
	for word in list:gsub("\\ ", "\0"):gsub("%$%$", "$"):gmatch("[^%s]+") do
		const name = word:gsub("%z", " ")
		usage:file(path.isAbsolute(name) and name or path.join(dir, name))
	end
	return true
end

--- What is named in the arguments: sources, objects, scripts for the linker, directories with libraries.
---@param usage lde.build.Usage
---@param args string[]
---@param dir string
function depfile.noteArguments(usage, args, dir)
	---@param name string
	const absolute = name -> path.isAbsolute(name) and name or path.join(dir, name)
	for index, arg in ipairs(args) do
		const library = arg:match("^%-L(.+)$") or args[index - 1] == "-L" and arg
		if library then
			usage:tree(absolute(library))
		elseif arg:sub(1, 1) ~= "-" then
			if arguments.isInput(args, index) then usage:file(absolute(arg)) end
		else
			const value = arg:match("[=,]([^=,]+)$")
			if value and fs.isfile(absolute(value)) then usage:file(absolute(value)) end
		end
	end
end

return depfile

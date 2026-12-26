--- Makes up command lines of lde.
const COMMANDS = {
	{ "run" }, { "run", "hi" }, { "run", "bad" }, { "run", "src/part.lua", "--", "a", "b" }, { "run", "--profile" }, { "test" }, { "test", "a" },
	{ "sync" }, { "sync" }, { "sync", "--locked" }, { "sync", "--offline" }, { "update" }, { "update", "one" }, { "outdated" }, { "tree" },
	{ "tree", "one" }, { "add", "json" }, { "add", "one", "--path", "../one" }, { "add", "rocks:lpeg" }, { "add", "gh:a/b" }, { "add", "--dev", "two", "--path", "../two" },
	{ "remove", "one" }, { "remove", "missing" }, { "compile", "--outfile", "out" }, { "bundle" }, { "bundle", "--bytecode" }, { "bloat" },
	{ "bundle", "--outfile", "x.lua" }, { "new", "fresh" }, { "init" }, { "completion", "bash" }, { "completion" }, { "help" }, { "help", "run" }, { "search", "json" },
	{ "x", "one" }, { "x", "json" }, { "install", "--path", "../one" }, { "uninstall", "one" }, { "-e", "print(1)" }, { "-e", "error('x')" }, { "-e", "x = = 1" },
	{ "src/init.lua" }, { "--version" }, { "--help" }, { "--lua", "-e", "print(1)" }, { "--lua", "src/init.lua" }, { "repl" }, { "logout" }, { "publish", "--dry-run" },
	{ "compile", "--target", "web" }, { "-C", "../one", "run" }, { "-C", "../missing", "run" }, { "--features", "x", "run" }, { "run", "--features", "y" },
	{ "--tree", "../tree", "install", "--path", "../one" }, {},
} ---@type string[][]

--- Of what is only one word, so that it can go anywhere.
const OPTIONS = {
	"--offline", "--locked", "--dev", "--no-default-features", "--all-features", "--features", "--release", "--force", "--global", "--json", "--quiet",
	"--profile", "--watch-x", "--path", "--git", "--branch", "--outfile", "--target", "--bytecode", "--help", "-C", "--", "-e", "--version",
}

---@param random fuzz.Random
---@return string[]
return function(random)
	const words = {} ---@type string[]
	for _, word in ipairs(random:pick(COMMANDS)) do words[#words + 1] = word end
	if random:chance(35) then
		for _ = 1, random:number(1, 3) do
			-- The command itself mostly stays, as nothing happens without one.
			const at = random:number(random:chance(8) and 1 or math.min(2, #words + 1), #words + 1)
			const kind = random:number(1, 4)
			if kind == 1 and words[at] then
				table.remove(words, at)
			elseif kind == 2 then
				table.insert(words, at, random:pick(OPTIONS))
			elseif kind == 3 and words[at] then
				words[at] = random:mutate(assert(words[at]))
			else
				table.insert(words, at, random:text())
			end
		end
	end
	-- A program can not get this one.
	for index, word in ipairs(words) do words[index] = word:gsub("%z", "") end
	return words
end

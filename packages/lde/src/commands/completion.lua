const errors = require("lde-core.base.error")
const list = require("lde.cli.list")
const options = require("lde.cli.options")

--- $DIRECTORIES and $FILES become the options whose value is one: completing these is what shells do best.
--- For all else they ask `lde __complete`.
const SCRIPTS = {
	bash = [==[
# lde shell completion for bash.
# Source it from ~/.bashrc:  eval "$(lde completion bash)"

_lde() {
	local cur prev
	cur="${COMP_WORDS[COMP_CWORD]}"
	prev="${COMP_WORDS[COMP_CWORD-1]}"

	local IFS=$'\n'

	# These are the shell's: it knows that a directory goes on after its slash, and quotes spaces.
	_lde_files() {
		compopt -o filenames 2>/dev/null
		COMPREPLY=( $(compgen "$1" -- "$cur") )
	}

	# Options that take a directory/file value: complete those directly.
	case "$prev" in
		$DIRECTORIES)
			_lde_files -d
			return 0
			;;
		$FILES)
			_lde_files -f
			return 0
			;;
	esac

	# Everything after `--` is positional.
	local w
	for w in "${COMP_WORDS[@]:1:COMP_CWORD-1}"; do
		if [ "$w" = "--" ]; then
			_lde_files -f
			return 0
		fi
	done

	COMPREPLY=( $(lde __complete "${COMP_WORDS[@]:1}" 2>/dev/null) )
	# `lde <file>` runs a Lua file, so a file may stand wherever nothing else fits.
	if [ ${#COMPREPLY[@]} -eq 0 ]; then _lde_files -f; fi
}

complete -F _lde lde
]==],

	zsh = [==[
#compdef lde
# lde shell completion for zsh.
# Source it from ~/.zshrc:  eval "$(lde completion zsh)"

_lde() {
	local curcontext="$curcontext" state line
	local -a completions

	case "${words[CURRENT-1]}" in
		$DIRECTORIES)
			_files -/
			return
			;;
		$FILES)
			_files
			return
			;;
	esac

	# Everything after `--` is positional.
	if (( ${words[(I)--]} )); then
		_files
		return
	fi

	completions=(${(f)"$(lde __complete "${(@)words[2,CURRENT]}" 2>/dev/null)"})
	if (( ${#completions} )); then
		compadd -a completions
	else
		_files
	fi
}

compdef _lde lde
]==],

	fish = [==[
# lde shell completion for fish.
# Source it from config.fish:  lde completion fish | source

function __lde_complete
	set -l tokens (commandline -opc)
	set -l n (count $tokens)

	if test $n -ge 2
		# Options that take a directory/file value: complete those directly.
		switch $tokens[-1]
			case $DIRECTORIES
				__fish_complete_directories (commandline -ct)
				return
			case $FILES
				__fish_complete_path (commandline -ct)
				return
		end
		# Everything after `--` is positional.
		if contains -- -- $tokens
			__fish_complete_path (commandline -ct)
			return
		end
	end

	set -l current (commandline -ct)
	set -l out (lde __complete $tokens[2..-1] "$current" 2>/dev/null)
	if test (count $out) -eq 0
		# `lde <file>` runs a Lua file, so a file may stand wherever nothing else fits.
		__fish_complete_path "$current"
	else
		for c in $out
			echo $c
		end
	end
end

complete -c lde -f -a '(__lde_complete)'
]==],
} ---@type table<string, string>

const SEPARATORS = { bash = "|", zsh = "|", fish = " " } ---@type table<string, string>

--- The options of all commands whose value is a file or a directory.
---@param kind "file" | "directory"
---@param separator string
---@return string
local function optionsWith(kind, separator)
	const names, seen = {}, {} ---@type string[], table<string, true>
	---@param available lde.CommandOption[]
	local function add(available)
		for _, option in ipairs(available) do
			if option.kind == kind and not seen[option.name] then
				seen[option.name] = true
				names[#names + 1] = option.name
				if option.short then names[#names + 1] = option.short end
			end
		end
	end
	add(options.everywhere)
	for _, name in ipairs(list.names()) do add(list.get(name).options or {}) end
	return table.concat(names, separator)
end

---@param args clap.Args
local function run(args)
	const shell = args:pop()
	if not shell then errors.raise("Usage: lde completion <bash|zsh|fish>") end ---@cast shell -nil
	const script, separator = SCRIPTS[shell], SEPARATORS[shell]
	if not script or not separator then
		errors.raise("Unknown shell: " .. shell .. " (supported: bash, zsh, fish)")
	end ---@cast script -nil
	---@cast separator -nil
	io.write((script:gsub("%$DIRECTORIES", optionsWith("directory", separator))
		:gsub("%$FILES", optionsWith("file", separator))))
end

---@type lde.Command
return {
	name = "completion",
	usage = "lde completion <bash|zsh|fish>",
	description = "Print a shell completion script. Add it to your shell rc, e.g. eval \"$(lde completion bash)\".",
	arguments = "<shell>  One of: bash, zsh, fish",
	complete = || -> { "bash", "zsh", "fish" },
	run = run,
}
